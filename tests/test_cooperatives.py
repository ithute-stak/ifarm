from concurrent.futures import ThreadPoolExecutor
from datetime import UTC, datetime
from uuid import uuid4

from test_production import client, farm

url = "/v1/cooperatives"


def book(c):
    result = c.get(url)
    assert result.is_success, result.text
    return result.json()


def act(c, action, **values):
    return c.post(url, json={"action": action, "request_id": str(uuid4()), **values})


def setup():
    host, member = client(), client()
    g = act(host, "create", title=str(uuid4())).json()["id"]
    req = act(member, "apply", group=g).json()["id"]
    assert act(member, "accept", group=g, application=req).status_code == 403
    assert act(host, "accept", group=g, application=req).is_success
    return host, member, g


def share(c, g, packs, size=30):
    s = farm(c)
    lot = c.post(
        "/v1/lots",
        json={
            "site": s,
            "product": "EGG",
            "batch": "Test",
            "pack": "Tray",
            "size": size,
            "price_minor": 6000,
            "until": "2099-01-01T00:00:00Z",
        },
    ).json()["lot"]
    event = {
        "kind": "opening",
        "amount": size * packs,
        "occurred": datetime.now(UTC).isoformat(),
        "request_id": str(uuid4()),
    }
    assert c.post("/v1/lots/" + lot + "/events", json=event).is_success
    offer = next(a for a in book(c)["offers"] if a["group"] is None)
    assert act(c, "share", offer=offer["id"], group=g).is_success
    return {"offer": offer["id"], "packs": packs, "price": 6000, "size": size}


def test_collective_orders():
    h, m, g = setup()
    b = client("buyer")
    lines = [share(h, g, 8), share(m, g, 7)]
    assert act(b, "apply", group=g).status_code == 403
    assert act(m, "unshare", group=g, offer=lines[0]["offer"]).status_code == 403
    assert sum(x["available"] for x in book(b)["market"] if x["group"] == g) == 15
    assert act(b, "checkout", group=g, lines=[lines[0]] * 2).status_code == 422
    assert (
        act(
            b, "checkout", group=g, lines=[lines[0], {**lines[1], "price": 1}]
        ).status_code
        == 409
    )
    assert not book(b)["orders"]
    args = {"group": g, "lines": lines, "request_id": str(uuid4())}
    result = act(b, "checkout", **args)
    assert result.is_success, result.text
    assert act(b, "checkout", **args).json() == result.json()
    orders = book(b)["orders"]
    assert len(orders) == 2 and sum(x["total"] for x in orders) == 90000
    assert {x["cart"] for x in orders} == {result.json()["id"]}
    assert not [x for x in book(b)["market"] if x["group"] == g]
    for seller in [h, m]:
        w = seller.get("/v1/workspace").json()
        assert w["lots"][0]["free"] == 0
        path = "/v1/orders/" + w["orders"][0]["id"] + "/"
        for state in ["confirmed", "collected"]:
            assert seller.post(path + state).is_success
    assert all(x["state"] == "collected" for x in book(b)["orders"])


def test_group_race():
    h, m, g = setup()
    buyers = [client("buyer"), client("buyer")]
    lines = sorted([share(h, g, 8), share(m, g, 7)], key=lambda x: x["offer"])
    assert (
        act(
            buyers[0], "checkout", group=g, lines=[lines[0], {**lines[1], "packs": 20}]
        ).status_code
        == 409
    )
    assert (
        sum(x["available"] for x in book(buyers[0])["market"] if x["group"] == g) == 15
    )
    with ThreadPoolExecutor(2) as pool:
        codes = list(
            pool.map(
                lambda b: act(b, "checkout", group=g, lines=lines).status_code, buyers
            )
        )
    assert sorted(codes) == [200, 409]


def test_buying_round():
    h, m, g = setup()
    outsider = client()
    args = {"group": g, "item": "Feed", "unit": "50 kg bag", "deadline": "2099-01-01"}
    assert act(m, "open", **args).status_code == 403
    k = act(h, "open", **args).json()["id"]
    values = {"group": g, "round": k}
    assert not book(outsider)["rounds"]
    assert act(outsider, "pledge", amount=5, **values).status_code == 403
    for person, n in [(h, 4), (m, 8), (m, 6)]:
        assert act(person, "pledge", amount=n, **values).is_success
    assert book(h)["rounds"][0]["total"] == 10
    assert act(m, "close", **values).status_code == 403
    share(m, g, 3)
    assert act(m, "leave", group=g).is_success
    assert book(h)["rounds"][0]["total"] == 4
    assert not [a for a in book(h)["market"] if a["group"] == g]
    assert act(h, "close", **values).is_success
    assert act(h, "pledge", amount=8, **values).status_code == 409


def test_market_overlap_and_pack_compatibility():
    host, member, g = setup()
    buyer, second = client("buyer"), client("buyer")
    left = share(host, g, 8)
    right = share(member, g, 7, size=12)
    assert act(buyer, "checkout", group=g, lines=[left, right]).status_code == 409
    assert not book(buyer)["orders"]
    normal = {
        "offer": left["offer"],
        "packs": 1,
        "price_minor": 6000,
        "size": 30,
        "request_id": str(uuid4()),
        "checkout": str(uuid4()),
    }
    assert second.post("/v1/holds", json=normal).is_success
    assert act(buyer, "checkout", group=g, lines=[left]).status_code == 409
    assert act(buyer, "checkout", group=g, lines=[{**left, "packs": 7}]).is_success
    assert host.get("/v1/workspace").json()["lots"][0]["free"] == 0
