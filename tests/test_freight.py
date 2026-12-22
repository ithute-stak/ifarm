from concurrent.futures import ThreadPoolExecutor
from uuid import uuid4

from test_logistics import book, client, due, listing, order, post, window


def invite(buyer, sale, *vehicles):
    times = window(vehicles[0])
    return post(buyer, "invite", sale=sale, vehicles=list(vehicles), district="Leribe",
                start=times["start"], end=times["end"])


def test_private_quotes_and_delivery():
    seller, buyer, carrier, path, sale = order()
    other = client()
    v, w = listing(carrier, 8), listing(other, 10)
    assert invite(seller, sale, v).status_code == 403
    assert invite(buyer, sale, v, listing(other, 7)).status_code == 422
    assert not book(carrier)["calls"]
    assert invite(buyer, sale, v, w).is_success
    assert not book(seller)["calls"]
    assert not book(client("buyer"))["calls"]
    a, b = [book(p)["calls"][0] for p in (carrier, other)]
    assert a["sale"] is None and len(a["bids"]) == 1
    qa, qb = a["bids"][0]["id"], b["bids"][0]["id"]
    assert post(other, "bid", bid=qa, amount=100).status_code == 403
    assert post(carrier, "bid", bid=qa, amount=5000).is_success
    assert post(carrier, "bid", bid=qa, amount=100).status_code == 409
    assert book(other)["calls"][0]["bids"] == b["bids"]
    assert post(other, "bid", bid=qb, amount=6000).is_success
    assert [bid["amount"] for bid in book(buyer)["calls"][0]["bids"]] == [5000,6000]
    assert post(buyer, "award", bid=qa, amount=1).status_code == 409
    assert post(carrier, "award", bid=qa, amount=5000).status_code == 403
    assert post(other, "withdraw_bid", bid=qb).is_success
    assert post(buyer, "award", bid=qb, amount=6000).status_code == 409
    args = dict(request_id=str(uuid4()), bid=qa, amount=5000)
    k = post(buyer, "award", **args).json()["id"]
    assert post(buyer, "award", **args).json()["id"] == k
    assert not book(other)["calls"]
    job = book(carrier)["bookings"][0]
    assert job["state"] == "accepted" and job["quote"] == 5000 and job["reference"]
    due(k)
    assert post(carrier, "start", booking=k).status_code == 409
    assert seller.post(path + "collected").is_success
    assert post(carrier, "start", booking=k).is_success
    assert post(buyer, "finish", booking=k).is_success
    assert book(buyer)["bookings"][0]["state"] == "completed"


def test_competing_awards():
    _, buyer, carrier, _, sale = order()
    other = client()
    assert invite(buyer, sale, listing(carrier,10), listing(other,10)).is_success
    bids = [book(p)["calls"][0]["bids"][0]["id"] for p in (carrier,other)]
    for p, bid in zip((carrier,other), bids):
        assert post(p, "bid", bid=bid, amount=4500).is_success
    with ThreadPoolExecutor(2) as pool:
        results = list(pool.map(lambda bid: post(buyer, "award", bid=bid, amount=4500).status_code, bids))
    assert sorted(results) == [200,409]
    assert len(book(buyer)["bookings"]) == 1


def test_closed_calls_and_calendar():
    seller, buyer, carrier, path, sale = order()
    v = listing(carrier, 10)
    first = invite(buyer, sale, v).json()["id"]
    assert post(buyer, "close_call", call=first).is_success
    assert invite(buyer, sale, v).is_success
    bid = book(carrier)["calls"][0]["bids"][0]["id"]
    assert post(carrier, "bid", bid=bid, amount=4500).is_success
    _, second, _, _, sale2 = order()
    direct = post(second, "book", sale=sale2, district="Leribe", **window(v)).json()["id"]
    assert post(carrier, "accept", booking=direct).is_success
    assert post(buyer, "award", bid=bid, amount=4500).status_code == 409
    assert seller.post(path+"cancelled").is_success
    assert not book(carrier)["calls"]
    assert post(buyer, "award", bid=bid, amount=4500).status_code == 409
