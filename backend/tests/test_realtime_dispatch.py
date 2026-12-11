from app import socketio
from app.auth import generate_token
from .test_socket_room_authorization import setup_ride, make_idemp, create_second_driver


def token(user):
    return generate_token(str(user['_id']), user['role'], user['email'])


def test_booking_notifies_only_eligible_driver_and_replay_is_silent(
        app, client, seed_user, seed_driver, mock_db_client):
    db = mock_db_client[app.config['MONGO_DB_NAME']]
    other = create_second_driver(db)
    db.driver_profiles.update_one({'driver_id': str(other['_id'])},
                                  {'$set': {'is_approved': False, 'approval_status': 'PENDING'}})
    eligible = socketio.test_client(app, auth={'token': token(seed_driver)})
    unapproved = socketio.test_client(app, auth={'token': token(other)})
    passenger = socketio.test_client(app, auth={'token': token(seed_user)})
    ride, _ = setup_ride(client, user_token=token(seed_user))
    events = eligible.get_received()
    notices = [event['args'][0] for event in events if event['name'] == 'ride_offer_available']
    assert len(notices) == 1
    assert notices[0]['ride_id'] == ride['id']
    assert set(notices[0]) == {'ride_id', 'timestamp'}
    assert not [e for e in unapproved.get_received() if e['name'] == 'ride_offer_available']
    assert not [e for e in passenger.get_received() if e['name'] == 'ride_offer_available']
    replay = client.post('/api/v1/rides/book', json={'quote_id': ride['quote_id']}, headers={
        'Authorization': 'Bearer ' + token(seed_user),
        'Idempotency-Key': make_idemp(ride['quote_id'][-12:]),
    })
    assert replay.status_code == 201
    assert not [e for e in eligible.get_received() if e['name'] == 'ride_offer_available']
    for sc in (eligible, unapproved, passenger):
        sc.disconnect()


def test_requesting_passenger_room_receives_acceptance(app, client, seed_user, seed_driver):
    ride, _ = setup_ride(client, user_token=token(seed_user))
    passenger = socketio.test_client(app, auth={'token': token(seed_user)})
    passenger.emit('join_ride_room', {'ride_id': ride['id']})
    assert any(e['name'] == 'room_joined' for e in passenger.get_received())
    response = client.post(f"/api/v1/rides/{ride['id']}/accept",
                           headers={'Authorization': 'Bearer ' + token(seed_driver)})
    assert response.status_code == 200
    events = passenger.get_received()
    assert any(e['name'] == 'ride_status_updated' and
               e['args'][0]['status'] == 'DRIVER_ASSIGNED' for e in events)
    passenger.disconnect()


def test_driver_cancellation_notifies_other_eligible_driver(app, client, seed_user, seed_driver, mock_db_client):
    db = mock_db_client[app.config['MONGO_DB_NAME']]
    other = create_second_driver(db)
    observer = socketio.test_client(app, auth={'token': token(other)})
    passenger = socketio.test_client(app, auth={'token': token(seed_user)})
    ride, _ = setup_ride(client, user_token=token(seed_user))
    passenger.emit('join_ride_room', {'ride_id': ride['id']})
    observer.get_received()
    passenger.get_received()
    auth = {'Authorization': 'Bearer ' + token(seed_driver)}
    assert client.post(f"/api/v1/rides/{ride['id']}/accept", headers=auth).status_code == 200
    passenger.get_received()
    response = client.post(f"/api/v1/rides/{ride['id']}/cancel", json={'reason': 'Test requeue'}, headers=auth)
    assert response.status_code == 200
    assert response.get_json()['ride']['status'] == 'REQUESTING'
    assert any(e['name'] == 'ride_offer_available' and e['args'][0]['ride_id'] == ride['id']
               for e in observer.get_received())
    assert any(e['name'] == 'ride_status_updated' and e['args'][0]['status'] == 'REQUESTING'
               for e in passenger.get_received())
    observer.disconnect()
    passenger.disconnect()


def test_passenger_cancellation_notifies_driver_to_remove_offer(app, client, seed_user, seed_driver):
    driver = socketio.test_client(app, auth={'token': token(seed_driver)})
    ride, _ = setup_ride(client, user_token=token(seed_user))
    driver.get_received()
    response = client.post(f"/api/v1/rides/{ride['id']}/cancel", json={'reason': 'Plans changed'},
                           headers={'Authorization': 'Bearer ' + token(seed_user)})
    assert response.status_code == 200
    assert any(e['name'] == 'ride_offer_available' and e['args'][0]['ride_id'] == ride['id']
               for e in driver.get_received())
    offers = client.get('/api/v1/rides/available-offers',
                        headers={'Authorization': 'Bearer ' + token(seed_driver)})
    assert not any(r['id'] == ride['id'] for r in offers.get_json()['available_offers'])
    driver.disconnect()
