import pytest
from unittest.mock import patch, MagicMock
import requests

from app.services.routing import (
    OSRMRouteProvider,
    CampusRoadCurvatureEstimator,
    ResilientCampusRouteAdapter,
    RouteResult,
    RoutingServiceUnavailableError,
    RouteNotFoundError,
    InvalidCoordinatesError,
    haversine_distance_meters,
)
from app.landmarks_catalogue import (
    VERIFIED_CAMPUS_LANDMARKS,
    SAMARU_SERVICE_POLYGON,
    KONGO_SERVICE_POLYGON,
    point_in_polygon,
    is_point_within_campus_polygon,
    is_point_within_campus,
    determine_campus_for_coordinates,
    find_nearest_landmark,
)

# ==============================================================================
# 1. Campus Road Curvature Estimator Tests
# ==============================================================================

def test_curvature_estimator_samaru_tortuosity():
    """Verify Samaru routes apply the empirical 1.25 ring-road curvature multiplier."""
    estimator = CampusRoadCurvatureEstimator()
    # North Gate to Senate Building
    lat1, lon1 = 11.15780, 7.64810
    lat2, lon2 = 11.15230, 7.65240

    straight = haversine_distance_meters(lat1, lon1, lat2, lon2)
    res = estimator.calculate_route(lat1, lon1, lat2, lon2, vehicle_category="TRICYCLE", campus="SAMARU")

    assert isinstance(res, RouteResult)
    assert res.provider == "fallback_curvature_model"
    assert res.is_fallback is True
    assert res.tortuosity_factor == 1.25
    expected_dist = int(round(straight * 1.25))
    assert res.distance_meters == expected_dist

def test_curvature_estimator_kongo_tortuosity():
    """Verify Kongo routes apply the empirical 1.30 contour curvature multiplier."""
    estimator = CampusRoadCurvatureEstimator()
    # Main Gate to Faculty of Law
    lat1, lon1 = 11.08540, 7.71210
    lat2, lon2 = 11.08620, 7.71450

    straight = haversine_distance_meters(lat1, lon1, lat2, lon2)
    res = estimator.calculate_route(lat1, lon1, lat2, lon2, vehicle_category="CAR", campus="KONGO")

    assert res.tortuosity_factor == 1.30
    assert res.vehicle_category == "CAR"
    expected_dist = int(round(straight * 1.30))
    assert res.distance_meters == expected_dist

def test_curvature_estimator_speed_profiles():
    """Verify tricycle speed (20 km/h) yields longer duration than car (30 km/h)."""
    estimator = CampusRoadCurvatureEstimator()
    lat1, lon1 = 11.16100, 7.64350  # Main Gate
    lat2, lon2 = 11.15230, 7.65240  # Senate

    res_tri = estimator.calculate_route(lat1, lon1, lat2, lon2, vehicle_category="TRICYCLE", campus="SAMARU")
    res_car = estimator.calculate_route(lat1, lon1, lat2, lon2, vehicle_category="CAR", campus="SAMARU")

    assert res_tri.distance_meters == res_car.distance_meters
    assert res_tri.duration_seconds > res_car.duration_seconds

def test_curvature_estimator_minimum_thresholds():
    """Verify short distances enforce minimum distance (50m) and duration floors."""
    estimator = CampusRoadCurvatureEstimator()
    # Two points 5 meters apart
    lat1, lon1 = 11.152300, 7.652400
    lat2, lon2 = 11.152310, 7.652405

    res = estimator.calculate_route(lat1, lon1, lat2, lon2, vehicle_category="TRICYCLE")
    assert res.distance_meters >= 50
    assert res.duration_seconds >= 60

def test_curvature_estimator_invalid_coordinates():
    """Verify coordinates outside [-90, 90] or [-180, 180] raise InvalidCoordinatesError."""
    estimator = CampusRoadCurvatureEstimator()
    with pytest.raises(InvalidCoordinatesError):
        estimator.calculate_route(95.0, 7.65, 11.15, 7.65)
    with pytest.raises(InvalidCoordinatesError):
        estimator.calculate_route(11.15, 185.0, 11.15, 7.65)

# ==============================================================================
# 2. Resilient Route Adapter Tests
# ==============================================================================

def test_resilient_adapter_primary_success():
    """Verify adapter returns primary OSRM result directly when available."""
    primary = MagicMock(spec=OSRMRouteProvider)
    primary.calculate_route.return_value = RouteResult(
        distance_meters=1850,
        duration_seconds=340,
        provider="osrm",
        is_fallback=False
    )
    fallback = MagicMock(spec=CampusRoadCurvatureEstimator)

    adapter = ResilientCampusRouteAdapter(primary_provider=primary, fallback_provider=fallback)
    result = adapter.calculate_route(11.1578, 7.6481, 11.1523, 7.6524)

    assert result.distance_meters == 1850
    assert result.provider == "osrm"
    assert result.is_fallback is False
    assert not fallback.calculate_route.called

def test_resilient_adapter_fallback_on_unavailability():
    """Verify adapter gracefully invokes fallback estimator when primary is unavailable."""
    primary = MagicMock(spec=OSRMRouteProvider)
    primary.calculate_route.side_effect = RoutingServiceUnavailableError("OSRM timed out.")
    fallback = CampusRoadCurvatureEstimator()

    adapter = ResilientCampusRouteAdapter(
        primary_provider=primary,
        fallback_provider=fallback,
        fallback_enabled=True
    )
    result = adapter.calculate_route(
        origin_lat=11.15780,
        origin_lng=7.64810,
        dest_lat=11.15230,
        dest_lng=7.65240,
        vehicle_category="TRICYCLE",
        campus="SAMARU"
    )

    assert result.is_fallback is True
    assert result.provider == "fallback_curvature_model"
    assert result.distance_meters > 0
    assert result.duration_seconds > 0

def test_resilient_adapter_propagates_route_not_found():
    """Verify adapter does NOT mask RouteNotFoundError with straight-line fallback."""
    primary = MagicMock(spec=OSRMRouteProvider)
    primary.calculate_route.side_effect = RouteNotFoundError("No road route exists.")
    fallback = MagicMock(spec=CampusRoadCurvatureEstimator)

    adapter = ResilientCampusRouteAdapter(primary_provider=primary, fallback_provider=fallback)
    with pytest.raises(RouteNotFoundError):
        adapter.calculate_route(11.15, 7.64, 11.20, 7.80)
    assert not fallback.calculate_route.called

def test_resilient_adapter_disabled_fallback_raises():
    """Verify adapter raises when fallback_enabled is set to False."""
    primary = MagicMock(spec=OSRMRouteProvider)
    primary.calculate_route.side_effect = RoutingServiceUnavailableError("OSRM down.")

    adapter = ResilientCampusRouteAdapter(primary_provider=primary, fallback_enabled=False)
    with pytest.raises(RoutingServiceUnavailableError):
        adapter.calculate_route(11.15, 7.64, 11.16, 7.65)

# ==============================================================================
# 3. Geospatial Polygon & Landmark Accuracy Tests
# ==============================================================================

def test_all_34_landmarks_inside_polygons():
    """Authoritative test: all 34 campus landmarks MUST fall strictly inside service polygons."""
    assert len(VERIFIED_CAMPUS_LANDMARKS) == 34
    for lm in VERIFIED_CAMPUS_LANDMARKS:
        coords = lm["location"]["coordinates"]
        lng, lat = coords[0], coords[1]
        campus = lm["campus"]
        assert campus in {"SAMARU", "KONGO"}
        assert is_point_within_campus_polygon(lat, lng, campus), (
            f"Landmark {lm['code']} ({lm['name']}) at ({lat}, {lng}) outside {campus} service polygon!"
        )

def test_landmark_verification_attributes_present():
    """Verify every landmark has explicit verification_source and verification_status."""
    allowed_statuses = {"VERIFIED_OSM_SURVEY", "VERIFIED_WIKIDATA_SATELLITE", "PROVISIONAL_NEEDS_FIELD_AUDIT"}
    for lm in VERIFIED_CAMPUS_LANDMARKS:
        assert "verification_source" in lm, f"Missing verification_source in {lm['code']}"
        assert lm["verification_source"], f"Empty verification_source in {lm['code']}"
        assert "verification_status" in lm, f"Missing verification_status in {lm['code']}"
        assert lm["verification_status"] in allowed_statuses, (
            f"Invalid verification_status '{lm['verification_status']}' in {lm['code']}"
        )

def test_polygon_rejection_of_off_campus_points():
    """Verify polygon correctly rejects points outside campus grounds."""
    # Zaria city centre (~8km south)
    assert not is_point_within_campus_polygon(11.07000, 7.71000, "SAMARU")
    assert not is_point_within_campus_polygon(11.07000, 7.71000, "KONGO")

    # Farmland north of Samaru (lat 11.175, lon 7.645)
    assert not is_point_within_campus_polygon(11.17500, 7.64500, "SAMARU")

    # Shika area north-west
    assert not is_point_within_campus_polygon(11.20000, 7.60000, "SAMARU")

def test_nearest_landmark_discovery():
    """Verify find_nearest_landmark identifies closest landmark and distance accurately."""
    # Point ~30m from Senate Building Roundabout (11.15240, 7.65240)
    lm, dist = find_nearest_landmark(11.15240, 7.65260, campus="SAMARU")
    assert lm is not None
    assert lm["code"] == "LND_SAMARU_SENATE"
    assert 0 < dist < 50

