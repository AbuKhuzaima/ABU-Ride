import pytest
from unittest.mock import patch
from pymongo.errors import ConnectionFailure

def test_health_endpoint_healthy(client):
    """Test 9: Health endpoint returns 200 OK when database is responsive."""
    response = client.get("/api/v1/health")
    assert response.status_code == 200
    data = response.get_json()
    assert data["status"] == "healthy"
    assert "components" in data
    assert data["components"]["api"]["status"] == "up"
    assert data["components"]["database"]["status"] == "connected"

def test_health_endpoint_database_failure(client, app):
    """Test 10: Health endpoint returns 503 when MongoDB connection fails."""
    with patch("app.routes.health.check_db_health") as mock_health:
        mock_health.return_value = (False, {"status": "disconnected", "error": "Server connection timeout"})
        
        response = client.get("/api/v1/health")
        assert response.status_code == 503
        data = response.get_json()
        assert data["status"] == "degraded"
        assert data["components"]["database"]["status"] == "disconnected"

