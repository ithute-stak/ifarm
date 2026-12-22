from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone
from uuid import uuid4

from test_health import sql
from test_production import client

search = {"product": "EGG", "lat": -28.9, "lon": 27.9, "metres": 5000, "packs": 15}


def stock(seller, lot, amount, kind="opening"):
    r = seller.post(
        f"/v1/lots/{lot}/events",
        json={
            "kind": kind,
            "amount": amount,
            "occurred": datetime.now(timezone.utc).isoformat(),
            "request_id": str(uuid4()),
        },
    )
    assert r.is_success, r.text


def offer(pack, count, lon, price=6000, size=30, area="Square", product="EGG"):
    seller = client()
    site = seller.post(
        "/v1/farms",
        json={
            "name": str(uuid4()), "district": "Leribe", "village": "Maputsoe",
            "lon": 28, "lat": -29, "pickup": area, "pickup_lon": lon, "pickup_lat": -28.9,
        },
    ).json()["site"]
    lot = seller.post(
        "/v1/lots",
        json={
            "site": site, "product": product, "batch": "Example", "pack": pack,
            "size": size, "price_minor": price, "until": "2099-01-01T00:00:00Z",
        },
    ).json()["lot"]
    stock(seller, lot, count * size)
    return seller, lot


def plans(c, pack, **kw):
    r = c.post("/v1/nearby/plans", json={**search, **kw})
    assert r.is_success, r.text
    return [x for x in r.json() if x["pack"] == pack]


def reserve(c, plan, **kw):
    return c.post(
        "/v1/nearby/reserve",
        json={**search, "token": plan["token"], "request_id": str(uuid4()), **kw},
    )


def workspace(c):
    return c.get("/v1/workspace").json()


def test_maputsoe_independent_checkout():
    pack = str(uuid4())
    a, _ = offer(pack, 8, 27.901, area="North")
    b, _ = offer(pack, 7, 27.915, area="South")
    buyer = client("buyer")
    assert not plans(a, pack)
    assert not plans(buyer, pack, metres=500)
    plan, = plans(buyer, pack)
    assert plan["total"] == 90000
    assert [l["packs"] for l in plan["lines"]] == [8, 7]
    assert set(plan["lines"][0]) == {"offer", "area", "price", "packs", "km"}
    assert reserve(buyer, plan, metres=500).status_code == 409
    key = str(uuid4())
    r = reserve(buyer, plan, request_id=key)
    assert r.is_success, r.text
    assert reserve(buyer, plan, request_id=key).json() == r.json()
    assert reserve(buyer, plan, request_id=key, packs=14).status_code == 409
    orders = workspace(buyer)["orders"]
    assert len(orders) == 2 and sum(x["total_minor"] for x in orders) == 90000
    assert {x["pickup"]["area"] for x in orders} == {"North", "South"}
    assert {x["pickup"]["checkout"] for x in orders} == {r.json()["checkout"]}
    assert not plans(buyer, pack)
    for seller in (a, b):
        w = workspace(seller)
        assert w["lots"][0]["free"] == 0
        assert "pickup" not in w["orders"][0]
        for stage in ("confirmed", "collected"):
            assert seller.post("/v1/orders/" + w["orders"][0]["id"] + "/" + stage).is_success


def test_split_competition():
    pack = str(uuid4())
    offer(pack, 8, 27.902)
    offer(pack, 7, 27.91)
    customers = [client("buyer"), client("buyer")]
    plan = plans(customers[0], pack)[0]
    with ThreadPoolExecutor(2) as pool:
        results = list(pool.map(lambda c: reserve(c, plan).status_code, customers))
    assert sorted(results) == [200, 409]
    assert sorted(len(workspace(c)["orders"]) for c in customers) == [0, 2]


def test_stale_and_incompatible():
    pack = str(uuid4())
    a, _ = offer(pack, 8, 27.902)
    b, lot = offer(pack, 7, 27.914)
    offer(pack, 12, 27.901, size=12)
    offer(pack, 10, 28.5)
    c = client("buyer")
    plan, = plans(c, pack)
    sql("UPDATE ifarm.lot SET grade='A' WHERE id=:lot", lot=lot)
    assert not plans(c, pack)
    sql("UPDATE ifarm.lot SET grade=NULL WHERE id=:lot", lot=lot)
    stock(b, lot, 30, "loss")
    assert not plans(c, pack)
    assert reserve(c, plan).status_code == 409
    assert workspace(a)["lots"][0]["free"] == 240
    assert not workspace(c)["orders"]


def test_maize_price_and_distance():
    pack = str(uuid4())
    for lon, price in [(27.901, 4000), (27.91, 3000), (27.92, 2000)]:
        offer(pack, 10, lon, price, size=25, product="MAIZE")
    c = client("buyer")
    options = plans(c, pack, product="MAIZE")
    assert {p["strategy"]: p["total"] for p in options} == {"price": 35000, "distance": 55000}
    assert all(p["unit"] == "kg" for p in options)
    chosen = options[0]
    sql("UPDATE ifarm.offer SET price_minor=1 WHERE id=:k", k=chosen["lines"][0]["offer"])
    assert reserve(c, chosen, product="MAIZE").status_code == 409
    assert not workspace(c)["orders"]
