from concurrent.futures import ThreadPoolExecutor
from datetime import UTC, datetime, timedelta
from uuid import uuid4

from test_cooperatives import act, share
from test_health import sql
from test_production import client, farm

url = "/v1/logistics"


def post(c, op, **args):
    return c.post(url, json={"action": op, "request_id": str(uuid4()), **args})


def book(c):
    res = c.get(url)
    assert res.is_success, res.text
    return res.json()


def listing(c, capacity=None):
    args = {
        "capacity": capacity,
        "kind": "vehicle" if capacity else "equipment",
        "site": farm(c),
        "name": str(uuid4()),
        "price": 5500,
    }
    r = post(c, "list", **args)
    assert r.is_success, r.text
    return r.json()["id"]


def window(resource):
    start = datetime.now(UTC) + timedelta(days=2)
    return {
        "resource": resource,
        "price": 5500,
        "start": start.isoformat(),
        "end": (start + timedelta(minutes=90)).isoformat(),
    }


def due(k):
    sql(
        "update ifarm.booking set starts_at=now()-interval '1 minute',ends_at=now()+interval '89 minutes' where id=:k",
        k=k,
    )


def test_equipment_race():
    p = client()
    customers = [client("buyer"), client("buyer")]
    r = listing(p)
    w = window(r)
    assert post(p, "book", **w).status_code == 403
    assert post(customers[0], "book", **{**w, "price": 1}).status_code == 409
    assert post(customers[0], "book", **{**w, "end": w["start"]}).status_code == 422
    ids = [post(c, "book", **w).json()["id"] for c in customers]
    assert post(customers[0], "accept", booking=ids[0]).status_code == 409
    assert post(p, "unlist", resource=r).status_code == 409
    with ThreadPoolExecutor(2) as pool:
        codes = list(pool.map(lambda k: post(p, "accept", booking=k).status_code, ids))
    assert sorted(codes) == [200, 409]
    i = codes.index(200)
    k, c = ids[i], customers[i]
    assert book(c)["bookings"][0]["quote"] == 11000
    assert post(customers[1 - i], "cancel", booking=k).status_code == 403
    assert post(c, "book", **w).status_code == 409
    assert post(p, "start", booking=k).status_code == 409
    due(k)
    assert post(p, "start", booking=k).is_success
    assert post(c, "cancel", booking=k).status_code == 409
    assert post(p, "finish", booking=k).status_code == 409
    assert post(c, "return", booking=k).is_success
    assert post(p, "finish", booking=k).is_success
    assert post(p, "cancel", booking=ids[1 - i]).is_success
    assert post(p, "unlist", resource=r).is_success


def order():
    seller, buyer, carrier = client(), client("buyer"), client()
    g = act(seller, "create", title=str(uuid4())).json()["id"]
    line = share(seller, g, 8)
    sale = act(buyer, "checkout", group=g, lines=[line]).json()["orders"][0]
    assert not book(buyer)["sales"]
    path = "/v1/orders/" + sale + "/"
    assert seller.post(path + "confirmed").is_success
    assert book(buyer)["sales"][0]["packs"] == 8
    return seller, buyer, carrier, path, sale


def test_delivery():
    s, b, p, path, sale = order()
    details = {"sale": sale, "district": "Leribe"}
    assert post(b, "book", **window(listing(p, 7)), **details).status_code == 422
    w = window(listing(p, 10))
    assert post(s, "book", **w, **details).status_code == 403
    key = str(uuid4())
    k = post(b, "book", request_id=key, **w, **details).json()["id"]
    assert post(b, "book", request_id=key, **w, **details).json()["id"] == k
    assert post(b, "book", **w, **details).status_code == 409
    assert post(p, "accept", booking=k).is_success
    job = book(p)["bookings"][0]
    assert job["sale"] is None and job["reference"] and job["destination"] == "Leribe"
    assert not book(s)["bookings"]
    due(k)
    assert post(p, "start", booking=k).status_code == 409
    assert s.post(path + "collected").is_success
    assert post(p, "start", booking=k).is_success
    assert post(p, "finish", booking=k).status_code == 409
    assert post(b, "finish", booking=k).is_success
    assert book(b)["bookings"][0]["state"] == "completed"
    assert s.get("/v1/workspace").json()["lots"][0]["free"] == 0


def test_cancelled_sale():
    s, b, p, path, sale = order()
    w = window(listing(p, 10))
    k = post(b, "book", **w, sale=sale, district="Leribe").json()["id"]
    assert post(p, "accept", booking=k).is_success
    assert s.post(path + "cancelled").is_success
    assert book(b)["bookings"][0]["state"] == "cancelled"
    assert post(p, "start", booking=k).status_code == 409
    assert post(p, "unlist", resource=w["resource"]).is_success
