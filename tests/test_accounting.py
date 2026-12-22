from concurrent.futures import ThreadPoolExecutor
from uuid import uuid4

from test_logistics import order
from test_production import DAY, client, farm, group, report, send

url = "/v1/accounting"


def book(c, day=DAY):
    r = c.get(url + "/" + day if day else url)
    assert r.is_success, r.text
    return r.json()


def post(c, f, **data):
    return c.post(url, json={"farm": f, "day": DAY, "request_id": str(uuid4()), **data})


def test_farm_month():
    c = client()
    s = farm(c)
    f = book(c)["farms"][0]["id"]
    assert send(
        c, s, "cash", day=DAY, direction="income", amount_minor=15000, category="Eggs"
    ).is_success
    assert send(
        c,
        s,
        "daily",
        day=DAY,
        group_id=group(c, s),
        gross=62,
        rejected=2,
        layers=80,
        feed_kg=5,
    ).is_success
    expense = {
        "action": "entry",
        "direction": "expense",
        "category": "Wages",
        "amount": 6000,
        "product": "EGG",
        "request_id": str(uuid4()),
    }
    with ThreadPoolExecutor(2) as pool:
        ids = list(pool.map(lambda _: post(c, f, **expense).json()["id"], range(2)))
    assert ids[0] == ids[1]
    assert post(c, f, **{**expense, "amount": 2500}).status_code == 409
    assert post(
        c, f, action="entry", direction="expense", amount=500, category="Fuel"
    ).is_success
    assert (
        post(
            c, f, **{**expense, "day": "2099-01-01", "request_id": str(uuid4())}
        ).status_code
        == 422
    )
    assert post(client(), f, **expense).status_code == 403
    assert client("buyer").get(url).status_code == 403
    assert report(c, s)["cash"]["net"] == 8500
    result = book(c)["farms"][0]
    assert (
        result["income"] == 15000
        and result["expenses"] == 6500
        and result["net"] == 8500
    )
    assert result["unassigned"] == 500 and len(result["entries"]) == 3
    assert result["costs"] == [
        {
            "name": "Chicken eggs",
            "unit": "each",
            "cost": 6000,
            "units": 60,
            "perUnit": 100,
        }
    ]
    assert not book(c, "2025-02-01")["farms"][0]["entries"]
    assert c.get(url + "/2025-01-02").status_code == 422
    assert post(
        c,
        f,
        action="entry",
        direction="expense",
        category="Feed",
        amount=500,
        product="MILK",
    ).is_success
    assert book(c)["farms"][0]["costs"][1]["perUnit"] is None


def test_plan_concurrency():
    c = client()
    farm(c)
    f = book(c)["farms"][0]["id"]
    plan = {
        "action": "plan",
        "revision": 0,
        "opening": -1000,
        "expected": 30000,
        "budget": 15000,
    }
    assert post(c, f, **plan).is_success
    assert post(c, f, **plan).status_code == 409
    assert post(
        c, f, action="entry", direction="expense", category="Seed", amount=16000
    ).is_success
    row = book(c)["farms"][0]["plan"]
    assert (
        row["remaining"] == -1000
        and row["balance"] == -17000
        and row["projected"] == 14000
    )
    plan["revision"] = 1
    with ThreadPoolExecutor(2) as pool:
        results = list(pool.map(lambda _: post(c, f, **plan).status_code, range(2)))
    assert sorted(results) == [200, 409]
    assert book(c)["farms"][0]["plan"]["revision"] == 2


def test_collected_separate_from_cash():
    seller, _buyer, other, path, _ = order()
    assert book(seller, None)["groups"][0]["gross"] == 0
    assert seller.post(path + "collected").is_success
    data = book(seller, None)
    assert data["groups"][0]["gross"] == 48000
    f = data["farms"][0]
    assert f["cooperative"] == f["collected"] == 48000 and f["income"] == 0
    assert not book(other, None)["groups"]


def test_separate_farms_and_worker_access():
    owner = client()
    site = farm(owner)
    first = book(owner)["farms"][0]["id"]
    farm(owner)
    assert post(
        owner,
        first,
        action="entry",
        direction="income",
        category="Farm gate",
        amount=12050,
    ).is_success
    rows = book(owner)["farms"]
    assert len(rows) == 2 and all(
        r["income"] == (12050 if r["id"] == first else 0) for r in rows
    )
    for role in ("worker", "manager"):
        member = client("buyer")
        person = member.get("/v1/workspace").json()["profile"]["id"]
        body = {"recipient": person, "role": role}
        if role == "worker":
            body["site"] = site
        code = owner.post("/v1/team/invite", json=body).json()["code"]
        org = member.post("/v1/team/accept", json={"code": code}).json()
        assert member.post("/v1/account/switch", json=org).is_success
        if role == "worker":
            assert member.get(url).status_code == 403
            assert (
                post(
                    member,
                    first,
                    action="entry",
                    direction="income",
                    category="Other",
                    amount=100,
                ).status_code
                == 403
            )
        else:
            assert book(member)["farms"] == rows
