import abc
import logging
import math
from dataclasses import dataclass
from typing import Optional, Dict, Any
import requests
from flask import current_app

from app.errors import APIError, ValidationError

logger = logging.getLogger(__name__)

# Campus-specific road tortuosity/curvature factors (uncalibrated heuristic estimates: curved roads vs straight lines)
# NOTE: These values represent heuristic ratio estimates (estimated road distance / geodesic Haversine distance),
# pending empirical field calibration via genuine on-campus GPS odometer traces.
CAMPUS_TORTUOSITY_FACTORS = {
    "SAMARU": 1.25,   # Uncalibrated heuristic estimate based on perimeter loop road and rectangular grid geometry
    "KONGO": 1.30,    # Uncalibrated heuristic estimate based on hilly terrain and curved contour alignments
    "DEFAULT": 1.25,
}

# Average operational campus transit speeds in meters per second
VEHICLE_SPEED_MPS = {
    "TRICYCLE": 20.0 / 3.6,  # ~5.56 m/s (20 km/h campus speed limit)
    "CAR": 30.0 / 3.6,       # ~8.33 m/s (30 km/h campus speed limit)
}

class RoutingError(APIError):
    """Base exception for routing failures."""
    status_code = 502
    code = "ROUTING_SERVICE_ERROR"
    message = "An error occurred while calculating route distance."

class RoutingServiceUnavailableError(RoutingError):
    """Raised when external routing provider is unreachable or times out."""
    status_code = 503
    code = "ROUTING_PROVIDER_UNAVAILABLE"
    message = "Campus routing provider is currently unreachable or timed out."

class RouteNotFoundError(RoutingError):
    """Raised when coordinates cannot be connected by navigable road."""
    status_code = 422
    code = "NO_ROAD_ROUTE_FOUND"
    message = "No navigable road route found between selected campus landmarks."

class InvalidCoordinatesError(ValidationError):
    """Raised when geographic coordinates are outside valid bounds."""
    code = "INVALID_COORDINATES"
    message = "Supplied coordinates are invalid or outside permissible campus geographic boundaries."

@dataclass
class RouteResult:
    """Standardized route calculation result."""
    distance_meters: int
    duration_seconds: int
    geometry: Optional[Dict[str, Any]] = None
    provider: str = "osrm"
    is_fallback: bool = False
    vehicle_category: str = "TRICYCLE"
    tortuosity_factor: float = 1.0

class RouteProvider(abc.ABC):
    """Abstract interface for road-distance calculation providers."""

    @abc.abstractmethod
    def calculate_route(
        self,
        origin_lat: float,
        origin_lng: float,
        dest_lat: float,
        dest_lng: float,
        vehicle_category: Optional[str] = None,
        campus: Optional[str] = None,
    ) -> RouteResult:
        """Calculate driving road distance and estimated travel duration."""
        pass

def haversine_distance_meters(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    """Calculate geodesic distance in meters using Haversine formula."""
    r = 6371000.0
    phi1, phi2 = math.radians(lat1), math.radians(lat2)
    delta_phi = math.radians(lat2 - lat1)
    delta_lambda = math.radians(lon2 - lon1)
    a = (math.sin(delta_phi / 2.0) ** 2 +
         math.cos(phi1) * math.cos(phi2) * (math.sin(delta_lambda / 2.0) ** 2))
    return r * 2.0 * math.atan2(math.sqrt(a), math.sqrt(1.0 - a))

class CampusRoadCurvatureEstimator(RouteProvider):
    """
    Resilient campus road-network estimator.
    Calculates deterministic estimated road distance by applying uncalibrated heuristic
    campus tortuosity factors to geodesic great-circle distances, and estimates vehicle-specific
    travel durations (Tricycle 20 km/h vs Car 30 km/h).
    NOTE: Distances produced by this estimator are heuristic estimates, not measured road distances.
    """

    def calculate_route(
        self,
        origin_lat: float,
        origin_lng: float,
        dest_lat: float,
        dest_lng: float,
        vehicle_category: Optional[str] = None,
        campus: Optional[str] = None,
    ) -> RouteResult:
        for lat, lng in [(origin_lat, origin_lng), (dest_lat, dest_lng)]:
            if not (-90.0 <= lat <= 90.0 and -180.0 <= lng <= 180.0):
                raise InvalidCoordinatesError(
                    f"Coordinates out of bounds: lat={lat}, lng={lng}."
                )

        straight_distance = haversine_distance_meters(origin_lat, origin_lng, dest_lat, dest_lng)
        clean_campus = (campus or "SAMARU").strip().upper()
        tortuosity = CAMPUS_TORTUOSITY_FACTORS.get(clean_campus, CAMPUS_TORTUOSITY_FACTORS["DEFAULT"])

        road_distance = int(round(straight_distance * tortuosity))
        if road_distance < 50:
            road_distance = 50

        clean_cat = (vehicle_category or "TRICYCLE").strip().upper()
        speed_mps = VEHICLE_SPEED_MPS.get(clean_cat, VEHICLE_SPEED_MPS["TRICYCLE"])

        # Add 30 seconds for stops, deceleration, and intersection yield
        duration = int(round(road_distance / speed_mps)) + 30
        if duration < 60:
            duration = 60

        return RouteResult(
            distance_meters=road_distance,
            duration_seconds=duration,
            geometry=None,
            provider="fallback_curvature_model",
            is_fallback=True,
            vehicle_category=clean_cat,
            tortuosity_factor=tortuosity,
        )

class OSRMRouteProvider(RouteProvider):
    """
    Open Source Routing Machine (OSRM) HTTP API provider.
    Strictly queries road-network routing.
    """

    def __init__(self, base_url: str = None, timeout: float = 5.0):
        self.base_url = (base_url or "http://router.project-osrm.org").rstrip("/")
        self.timeout = timeout

    def calculate_route(
        self,
        origin_lat: float,
        origin_lng: float,
        dest_lat: float,
        dest_lng: float,
        vehicle_category: Optional[str] = None,
        campus: Optional[str] = None,
    ) -> RouteResult:
        # Validate coordinate bounds (-90 <= lat <= 90, -180 <= lng <= 180)
        for lat, lng in [(origin_lat, origin_lng), (dest_lat, dest_lng)]:
            if not (-90.0 <= lat <= 90.0 and -180.0 <= lng <= 180.0):
                raise InvalidCoordinatesError(
                    f"Coordinates out of bounds: lat={lat}, lng={lng}. "
                    "Latitude must be in [-90, 90], longitude in [-180, 180]."
                )

        # OSRM coordinate syntax expects {longitude},{latitude};{longitude},{latitude}
        endpoint = (
            f"{self.base_url}/route/v1/driving/"
            f"{origin_lng},{origin_lat};{dest_lng},{dest_lat}"
            "?overview=full&geometries=geojson"
        )

        try:
            logger.info(f"Querying OSRM road distance: ({origin_lat},{origin_lng}) -> ({dest_lat},{dest_lng})")
            response = requests.get(endpoint, timeout=self.timeout)
            
            if response.status_code >= 500:
                raise RoutingServiceUnavailableError(
                    f"OSRM service returned HTTP {response.status_code}.",
                    details={"provider_status": response.status_code}
                )

            data = response.json()
            code = data.get("code")

            if code == "Ok":
                routes = data.get("routes", [])
                if not routes:
                    raise RouteNotFoundError("OSRM reported success but returned an empty routes array.")
                
                primary_route = routes[0]
                raw_distance = primary_route.get("distance")
                raw_duration = primary_route.get("duration")

                if raw_distance is None or raw_duration is None:
                    raise RouteNotFoundError("OSRM route response omitted distance or duration metrics.")

                try:
                    dist_val = float(raw_distance)
                    dur_val = float(raw_duration)
                except (ValueError, TypeError):
                    raise RouteNotFoundError("OSRM returned malformed non-numeric route metrics.")

                if not math.isfinite(dist_val) or not math.isfinite(dur_val):
                    raise RouteNotFoundError("OSRM returned non-finite route metrics (NaN or Infinity).")

                distance = int(round(dist_val))
                duration = int(round(dur_val))

                if distance <= 0 or duration < 0:
                    raise RouteNotFoundError("Computed road distance was zero or negative.")

                # If vehicle category is explicitly TRICYCLE and not default car, adjust duration
                clean_cat = (vehicle_category or "").strip().upper()
                if clean_cat == "TRICYCLE" and current_app and current_app.config.get("ADJUST_TRICYCLE_DURATION", False):
                    duration = int(round(duration * 1.35))

                max_dist = 50000
                if current_app:
                    max_dist = current_app.config.get("MAX_ROUTE_DISTANCE_METERS", 50000)

                if distance > max_dist:
                    raise RouteNotFoundError(
                        f"Calculated road distance ({distance}m) exceeds defensive campus distance ceiling ({max_dist}m)."
                    )

                return RouteResult(
                    distance_meters=distance,
                    duration_seconds=duration,
                    geometry=primary_route.get("geometry"),
                    provider="osrm",
                    is_fallback=False,
                    vehicle_category=clean_cat or "CAR",
                    tortuosity_factor=1.0,
                )

            elif code == "NoRoute":
                raise RouteNotFoundError(
                    "OSRM could not find a navigable road connection between the specified locations."
                )
            elif code == "InvalidQuery":
                raise InvalidCoordinatesError("OSRM rejected the query coordinates as invalid.")
            else:
                raise RoutingError(
                    f"OSRM returned unexpected status code: {code}",
                    details={"osrm_code": code}
                )

        except requests.exceptions.Timeout:
            logger.error("OSRM route calculation timed out.")
            raise RoutingServiceUnavailableError("Routing provider timed out while calculating campus road distance.")
        except requests.exceptions.RequestException as ex:
            logger.error(f"Network error communicating with OSRM: {ex}")
            raise RoutingServiceUnavailableError(f"Network failure connecting to routing service: {str(ex)}")

class ResilientCampusRouteAdapter(RouteProvider):
    """
    Composite routing adapter.
    Delegates primarily to OSRM. If external OSRM is unreachable or times out,
    and fallback_enabled is True, it falls back gracefully to the deterministic
    CampusRoadCurvatureEstimator, logging telemetry without breaking booking quotes.
    """

    def __init__(
        self,
        primary_provider: RouteProvider,
        fallback_provider: Optional[RouteProvider] = None,
        fallback_enabled: bool = True
    ):
        self.primary_provider = primary_provider
        self.fallback_provider = fallback_provider or CampusRoadCurvatureEstimator()
        self.fallback_enabled = fallback_enabled

    def calculate_route(
        self,
        origin_lat: float,
        origin_lng: float,
        dest_lat: float,
        dest_lng: float,
        vehicle_category: Optional[str] = None,
        campus: Optional[str] = None,
    ) -> RouteResult:
        try:
            return self.primary_provider.calculate_route(
                origin_lat,
                origin_lng,
                dest_lat,
                dest_lng,
                vehicle_category=vehicle_category,
                campus=campus,
            )
        except RoutingServiceUnavailableError as ex:
            if not self.fallback_enabled:
                raise
            logger.warning(
                f"External routing provider unavailable ({ex.message}). "
                "Engaging resilient campus road curvature estimator."
            )
            return self.fallback_provider.calculate_route(
                origin_lat,
                origin_lng,
                dest_lat,
                dest_lng,
                vehicle_category=vehicle_category,
                campus=campus,
            )

class MockRouteProvider(RouteProvider):
    """Predictable in-memory routing provider for automated tests and offline development."""

    def __init__(self, fixed_distance: int = 1500, fixed_duration: int = 360, failure_mode: str = None):
        self.fixed_distance = fixed_distance
        self.fixed_duration = fixed_duration
        self.failure_mode = failure_mode  # None, "timeout", "no_route", "unavailable"

    def calculate_route(
        self,
        origin_lat: float,
        origin_lng: float,
        dest_lat: float,
        dest_lng: float,
        vehicle_category: Optional[str] = None,
        campus: Optional[str] = None,
    ) -> RouteResult:
        if self.failure_mode == "timeout":
            raise RoutingServiceUnavailableError("Mocked routing timeout triggered.")
        elif self.failure_mode == "no_route":
            raise RouteNotFoundError("Mocked no-route condition triggered.")
        elif self.failure_mode == "unavailable":
            raise RoutingServiceUnavailableError("Mocked service unavailable condition.")

        return RouteResult(
            distance_meters=self.fixed_distance,
            duration_seconds=self.fixed_duration,
            vehicle_category=vehicle_category,
            provider="mock",
            is_fallback=False,
            tortuosity_factor=1.0,
        )

def get_routing_provider(app=None) -> RouteProvider:
    """Retrieve configured route provider instance based on application config."""
    from flask import current_app
    active_app = app or current_app
    
    provider_name = active_app.config.get("ROUTING_PROVIDER", "osrm").lower()
    
    if provider_name == "mock":
        return MockRouteProvider()
    
    base_url = active_app.config.get("OSRM_BASE_URL", "http://router.project-osrm.org")
    timeout = active_app.config.get("ROUTING_TIMEOUT_SECONDS", 5.0)
    fallback_enabled = active_app.config.get("ROUTING_FALLBACK_ENABLED", True)
    
    osrm = OSRMRouteProvider(base_url=base_url, timeout=timeout)
    return ResilientCampusRouteAdapter(osrm, fallback_enabled=fallback_enabled)
