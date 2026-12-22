from concurrent.futures import ThreadPoolExecutor
from uuid import uuid4

from test_logistics import book, client, due, listing, post, window
from test_nearby import offer, plans, reserve, workspace


def split():
    pack = str(uuid4())
    sellers = [offer(pack, 8, 27.901, area="North")[0], offer(pack, 7, 27.915, area="South")[0]]
    buyer = client("buyer")
    plan, = plans(buyer, pack)
    assert reserve(buyer, plan).is_success
    ids = [workspace(p)["orders"][0]["id"] for p in sellers]
    for p, sale in zip(sellers, ids):
        assert p.post(f"/v1/orders/{sale}/confirmed").is_success
    return buyer, sellers, ids


def ask(buyer, ids, vehicle, **kw):
    w = window(vehicle)
    return post(buyer, "invite", sale=ids[0], additional_sales=ids[1:], vehicles=[vehicle],
                start=w["start"], end=w["end"], district="Leribe", **kw)


def quote(buyer, ids, carrier):
    v = listing(carrier, 15)
    assert ask(buyer, ids, v).is_success
    call, = book(carrier)["calls"]
    assert call["packs"] == 15
    assert [s["sale"] for s in call["stops"]] == [None, None]
    bid = call["bids"][0]["id"]
    assert post(carrier, "bid", bid=bid, amount=7500).is_success
    return dict(bid=bid, amount=7500)


def test_combined_delivery():
    buyer, sellers, ids = split()
    carrier = client()
    small = listing(carrier, 14)
    assert ask(buyer, ids, small).status_code == 422
    assert not book(carrier)["calls"]
    assert ask(buyer, [ids[0],ids[0]], small).status_code == 422
    assert ask(client("buyer"), ids, small).status_code == 403
    args = quote(buyer, ids, carrier)
    assert not book(sellers[0])["calls"]
    assert ask(buyer, ids[::-1], small).status_code == 409
    key = str(uuid4())
    job = post(buyer, "award", request_id=key, **args).json()["id"]
    assert post(buyer, "award", request_id=key, **args).json()["id"] == job
    assert not book(buyer)["sales"]
    assert post(buyer, "book", sale=ids[1], district="Leribe", **window(small)).status_code == 409
    due(job)
    for seller, sale in zip(sellers,ids):
        assert post(carrier, "start", booking=job).status_code == 409
        assert seller.post(f"/v1/orders/{sale}/collected").is_success
    assert post(carrier, "start", booking=job).is_success
    assert post(buyer, "finish", booking=job).is_success
    receipt, = book(buyer)["bookings"]
    assert receipt["finished"] and receipt["reference"] and receipt["quote"] == 7500
    assert receipt["packs"] == 15 and receipt["state"] == "completed"
    assert [s["pickup"] for s in receipt["stops"]] == ["North","South"]
    assert all(s["collected_at"] for s in receipt["stops"])
    assert [s["sale"] for s in receipt["stops"]] == ids


def test_secondary_seller_cancellation():
    buyer, sellers, ids = split()
    carrier = client()
    args = quote(buyer, ids, carrier)
    assert post(buyer, "award", **args).is_success
    assert sellers[1].post(f"/v1/orders/{ids[1]}/cancelled").is_success
    assert book(carrier)["bookings"][0]["state"] == "cancelled"
    assert [s["id"] for s in book(buyer)["sales"]] == ids[:1]
    assert sellers[0].post(f"/v1/orders/{ids[0]}/collected").is_success
    previous = book(carrier)["bookings"][0]["stops"][0]
    assert previous["state"] == "confirmed" and previous["collected_at"] is None


def test_direct_booking_races_trip():
    buyer, _, ids = split()
    args = quote(buyer, ids, client())
    vehicle = listing(client(), 7)
    with ThreadPoolExecutor(2) as pool:
        award = pool.submit(post, buyer, "award", **args)
        direct = pool.submit(post, buyer, "book", sale=ids[1], district="Leribe", **window(vehicle))
        assert sorted([award.result().status_code,direct.result().status_code]) == [200,409]
    assert len(book(buyer)["bookings"]) == 1
    assert not book(buyer)["calls"]
