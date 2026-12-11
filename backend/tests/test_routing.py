import pytest
from unittest.mock import patch, MagicMock
import requests

from app.services.routing import (
    OSRMRouteProvider,
    RouteNotFoundError,
    RoutingServiceUnavailableError,
    InvalidCoordinatesError,
    RouteResult
)

def test_osrm_provider_successful_route():
    """Verify OSRM route provider parses valid route response accurately."""
    provider = OSRMRouteProvider(base_url="http://mock-osrm.local", timeout=3.0)
    
    mock_response = MagicMock()
    mock_response.status_code = 200
    mock_response.json.return_value = {
        "code": "Ok",
        "routes": [
            {
                "distance": 2450.4,
                "duration": 482.1,
                "geometry": "encoded_polyline_string"
            }
        ]
    }

    with patch("requests.get", return_value=mock_response) as mock_get:
        res = provider.calculate_route(
            origin_lat=11.1578,
            origin_lng=7.6481,
            dest_lat=11.1523,
            dest_lng=7.6524
        )

        assert isinstance(res, RouteResult)
        assert res.distance_meters == 2450
        assert res.duration_seconds == 482
        assert res.geometry == "encoded_polyline_string"
        assert mock_get.called

def test_osrm_provider_no_route_found():
    """Verify OSRM provider raises RouteNotFoundError when no navigable road exists."""
    provider = OSRMRouteProvider(base_url="http://mock-osrm.local")
    
    mock_response = MagicMock()
    mock_response.status_code = 200
    mock_response.json.return_value = {
        "code": "NoRoute",
        "routes": []
    }

    with patch("requests.get", return_value=mock_response):
        with pytest.raises(RouteNotFoundError) as exc_info:
            provider.calculate_route(11.15, 7.64, 11.20, 7.80)
        assert "navigable road" in str(exc_info.value).lower()

def test_osrm_provider_timeout_handling():
    """Verify OSRM provider raises RoutingServiceUnavailableError on request timeout."""
    provider = OSRMRouteProvider(base_url="http://mock-osrm.local")

    with patch("requests.get", side_effect=requests.exceptions.Timeout):
        with pytest.raises(RoutingServiceUnavailableError) as exc_info:
            provider.calculate_route(11.15, 7.64, 11.16, 7.65)
        assert "timed out" in str(exc_info.value)

def test_osrm_provider_connection_failure():
    """Verify OSRM provider raises RoutingServiceUnavailableError on network failure."""
    provider = OSRMRouteProvider(base_url="http://mock-osrm.local")

    with patch("requests.get", side_effect=requests.exceptions.ConnectionError("Connection refused")):
        with pytest.raises(RoutingServiceUnavailableError) as exc_info:
            provider.calculate_route(11.15, 7.64, 11.16, 7.65)
        assert "Network failure" in str(exc_info.value)

def test_osrm_provider_invalid_coordinates():
    """Verify OSRM provider rejects out-of-bounds latitude/longitude before making request."""
    provider = OSRMRouteProvider()

    with patch("requests.get") as mock_get:
        # Latitude > 90
        with pytest.raises(InvalidCoordinatesError):
            provider.calculate_route(origin_lat=95.0, origin_lng=7.64, dest_lat=11.15, dest_lng=7.65)
        
        # Longitude < -180
        with pytest.raises(InvalidCoordinatesError):
            provider.calculate_route(origin_lat=11.15, origin_lng=-185.0, dest_lat=11.15, dest_lng=7.65)

        assert not mock_get.called

def test_no_silent_fallback_to_straight_line():
    """Verify OSRM provider NEVER silently substitutes Euclidean distance when service fails."""
    provider = OSRMRouteProvider()
    
    mock_response = MagicMock()
    mock_response.status_code = 500

    with patch("requests.get", return_value=mock_response):
        with pytest.raises(RoutingServiceUnavailableError):
            provider.calculate_route(11.1578, 7.6481, 11.1523, 7.6524)
