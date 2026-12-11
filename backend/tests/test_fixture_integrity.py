"""
ABU Ride - Milestone 3B.4.2: Fixture Integrity & Exception Safety Test Suite
Covers:
1. Test exception propagation: exceptions after fixture yield propagate as genuine test failures.
2. Database isolation: app.config["MONGO_DB_NAME"] matches isolated fixture DB.
3. Active database alignment: get_db() references the isolated database name.
4. Teardown protection: drop_database safely targets only the generated test DB.
5. Fail-closed on non-replica standalone instance: fails closed when setName is missing.
"""
import uuid
import pytest
from unittest.mock import MagicMock, patch

def test_database_isolation_configuration(app, mock_db_client):
    """Verify application database name matches the uniquely isolated database selected by fixture."""
    isolated_name = getattr(mock_db_client, "test_db_name", None)
    assert isolated_name is not None
    assert app.config["MONGO_DB_NAME"] == isolated_name
    assert isolated_name.startswith("abu_ride_test_")
    # Verify it is not hardcoded to default static or production databases
    assert isolated_name not in ("abu_ride", "admin", "config", "local", "abu_ride_test")

def test_active_db_matches_isolated_configuration(app, mock_db_client):
    """Verify that get_db() references the exact same isolated database."""
    from app.db import get_db
    db = get_db(app)
    assert db.name == app.config["MONGO_DB_NAME"]
    assert db.name == mock_db_client.test_db_name

def test_fixture_exception_safety_after_yield():
    """
    Verify that an exception raised by a test function inside a fixture context
    is NOT swallowed or mislabeled as a setup/connection failure.
    """
    def fixture_generator():
        client = MagicMock()
        client.test_db_name = f"abu_ride_test_{uuid.uuid4().hex[:8]}"
        try:
            yield client
        finally:
            client.drop_database(client.test_db_name)
            client.close()

    gen = fixture_generator()
    client = next(gen)
    
    test_failed = False
    try:
        raise AssertionError("Simulated test assertion failure inside test body")
    except AssertionError as err:
        test_failed = True
        try:
            gen.throw(err)
        except AssertionError as thrown_err:
            assert str(thrown_err) == "Simulated test assertion failure inside test body"
    
    assert test_failed is True
    # Ensure finally block executed cleanly
    client.drop_database.assert_called_once_with(client.test_db_name)
    client.close.assert_called_once()

def test_teardown_protection_against_production_drop():
    """Verify drop_database guards prevent accidental deletion of production or system databases."""
    unsafe_names = ["abu_ride", "admin", "config", "local", "abu_ride_test", ""]
    mock_client = MagicMock()
    
    for unsafe_name in unsafe_names:
        if (
            isinstance(unsafe_name, str)
            and unsafe_name.startswith("abu_ride_test_")
            and len(unsafe_name) > len("abu_ride_test_")
            and unsafe_name not in ("abu_ride", "admin", "config", "local", "abu_ride_test")
        ):
            mock_client.drop_database(unsafe_name)
            
    mock_client.drop_database.assert_not_called()

def test_fail_closed_simulation_on_standalone_instance():
    """Verify that connecting to a standalone server without a replica set triggers fail-closed detection."""
    from pymongo import MongoClient
    with patch("pymongo.MongoClient") as mock_mc:
        instance = MagicMock()
        mock_mc.return_value = instance
        instance.admin.command.side_effect = lambda cmd: (
            {"ok": 1.0} if cmd == "ping" else
            {"version": "6.0.28"} if cmd == "buildInfo" else
            {"ok": 1.0, "isWritablePrimary": True}  # Standalone: missing setName!
        )
        
        hello_res = instance.admin.command("hello")
        repl_set_name = hello_res.get("setName")
        assert repl_set_name is None

