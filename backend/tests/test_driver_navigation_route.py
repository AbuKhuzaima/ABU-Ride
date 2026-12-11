from bson import ObjectId

from app.auth import generate_token
from app.services.routing import RouteResult


class RealRoadRouteProvider:
    def __init__(self, *, provider="osrm", is_fallback=False, geometry=None):
        self.provider = provider
        self.is_fallback = is_fallback
        self.geometry = geometry or {
            "type": "LineString",
            "coordinates": [[7.64, 11.15], [7.65, 11.16]],
        }
        self.calls = []

    def calculate_route(self, *args, **kwargs):
        self.calls.append((args, kwargs))
        return RouteResult(
            distance_meters=1450,
            duration_seconds=390,
            geometry=self.geometry,
            provider=self.provider,
            is_fallback=self.is_fallback,
        )


def _assigned_ride(mock_db_client, app, driver, *, status="DRIVER_ASSIGNED", assigned_driver=None):
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    ride_id = ObjectId()
    db["rides"].insert_one({
        "_id": ride_id,
        "driver_id": assigned_driver or str(driver["_id"]),
        "status": status,
        "vehicle_category": "TRICYCLE",
        "pickup": {
            "name": "Senate Building",
            "campus": "SAMARU",
            "latitude": 11.1523,
            "longitude": 7.6534,
        },
        "destination": {
            "name": "North Gate",
            "campus": "SAMARU",
            "latitude": 11.1578,
            "longitude": 7.6481,
        },
    })
    return str(ride_id)


def _driver_headers(driver):
    token = generate_token(str(driver["_id"]), driver["role"], driver["email"])
    return {"Authorization": f"Bearer {token}"}


def test_assigned_driver_gets_real_route_to_pickup(
    client, app, mock_db_client, seed_driver, monkeypatch
):
    ride_id = _assigned_ride(mock_db_client, app, seed_driver)
    provider = RealRoadRouteProvider()
    monkeypatch.setattr("app.routes.rides.get_routing_provider", lambda app=None: provider)

    response = client.post(
        f"/api/v1/rides/{ride_id}/navigation-route",
        json={"latitude": 11.1500, "longitude": 7.6400},
        headers=_driver_headers(seed_driver),
    )

    assert response.status_code == 200
    body = response.get_json()
    assert body["road_navigation_available"] is True
    assert body["target"] == "pickup"
    assert body["target_name"] == "Senate Building"
    assert body["distance_meters"] == 1450
    assert body["duration_seconds"] == 390
    assert body["geometry"] == provider.geometry
    assert provider.calls[0][0][:2] == (11.15, 7.64)


def test_in_progress_driver_gets_route_to_destination(
    client, app, mock_db_client, seed_driver, monkeypatch
):
    ride_id = _assigned_ride(
        mock_db_client, app, seed_driver, status="TRIP_IN_PROGRESS"
    )
    provider = RealRoadRouteProvider()
    monkeypatch.setattr("app.routes.rides.get_routing_provider", lambda app=None: provider)

    response = client.post(
        f"/api/v1/rides/{ride_id}/navigation-route",
        json={"latitude": 11.1523, "longitude": 7.6534},
        headers=_driver_headers(seed_driver),
    )

    assert response.status_code == 200
    assert response.get_json()["target"] == "destination"
    assert response.get_json()["target_name"] == "North Gate"


def test_former_driver_cannot_retrieve_requeued_ride_route(
    client, app, mock_db_client, seed_driver, monkeypatch
):
    ride_id = _assigned_ride(
        mock_db_client,
        app,
        seed_driver,
        status="REQUESTING",
        assigned_driver="another-driver-id",
    )
    provider = RealRoadRouteProvider()
    monkeypatch.setattr("app.routes.rides.get_routing_provider", lambda app=None: provider)

    response = client.post(
        f"/api/v1/rides/{ride_id}/navigation-route",
        json={"latitude": 11.15, "longitude": 7.64},
        headers=_driver_headers(seed_driver),
    )

    assert response.status_code == 403
    assert provider.calls == []


def test_arrived_ride_does_not_request_or_return_new_route(
    client, app, mock_db_client, seed_driver, monkeypatch
):
    ride_id = _assigned_ride(
        mock_db_client, app, seed_driver, status="DRIVER_ARRIVED"
    )
    provider = RealRoadRouteProvider()
    monkeypatch.setattr("app.routes.rides.get_routing_provider", lambda app=None: provider)

    response = client.post(
        f"/api/v1/rides/{ride_id}/navigation-route",
        json={"latitude": 11.15, "longitude": 7.64},
        headers=_driver_headers(seed_driver),
    )

    assert response.status_code == 409
    assert response.get_json()["error"]["code"] == "NAVIGATION_NOT_ACTIVE"
    assert provider.calls == []


def test_fallback_route_never_returns_fake_geometry_or_eta(
    client, app, mock_db_client, seed_driver, monkeypatch
):
    ride_id = _assigned_ride(mock_db_client, app, seed_driver)
    provider = RealRoadRouteProvider(
        provider="fallback_curvature_model",
        is_fallback=True,
        geometry=None,
    )
    monkeypatch.setattr("app.routes.rides.get_routing_provider", lambda app=None: provider)

    response = client.post(
        f"/api/v1/rides/{ride_id}/navigation-route",
        json={"latitude": 11.15, "longitude": 7.64},
        headers=_driver_headers(seed_driver),
    )

    assert response.status_code == 200
    body = response.get_json()
    assert body["road_navigation_available"] is False
    assert "distance_meters" not in body
    assert "duration_seconds" not in body
    assert "geometry" not in body
