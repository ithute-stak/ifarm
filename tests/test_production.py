from datetime import datetime, timezone
from uuid import uuid4
from concurrent.futures import ThreadPoolExecutor
from fastapi.testclient import TestClient
from api.main import app

DAY = "2025-01-01"
BASE = "/v1/production"


def client(role="farmer"):
    # Each synthetic workspace uses its own client address. Keep login throttling active.
    c = TestClient(app, client=(f"farm-{uuid4().hex}.test", 50000))
    result = c.post(
        "/v1/auth/register",
        json=dict(
            email=f"{uuid4()}@example.org",
            name="Test",
            password=str(uuid4()),
            workspace="Farm",
            kind=role,
        ),
    )
    assert result.is_success, result.text
    c.headers.update({"Authorization": "Bearer " + result.json()["token"]})
    return c


def farm(c):
    return c.post(
        "/v1/farms",
        json=dict(
            name=str(uuid4()),
            village="Peka",
            district="Leribe",
            lon=28,
            lat=-29,
            pickup="Square",
            pickup_lon=28.1,
            pickup_lat=-29,
        ),
    ).json()["site"]


def send(c, s, action, **kwargs):
    return c.post(
        BASE,
        json=dict(
            site=s, action=action, **dict({"request_id": str(uuid4())}, **kwargs)
        ),
    )


def report(c, s):
    r = c.post(BASE + "/report", json=dict(site=s, start=DAY, end="2025-12-31"))
    assert r.is_success, r.text
    return r.json()


def group(c, s, species="chicken"):
    response = send(
        c,
        s,
        "group",
        name=species,
        count=100,
        layers=80 if species == "chicken" else 0,
        day=DAY,
        species=species,
    )
    assert response.is_success, response.text
    return response.json()["id"]


def test_stock_once():
    c = client()
    s = farm(c)
    g = group(c, s)
    data = dict(
        day=DAY,
        group_id=g,
        gross=93,
        rejected=3,
        layers=80,
        feed_kg=10.2,
        deaths=2,
        additions=1,
        departures=3,
        request_id=str(uuid4()),
    )
    with ThreadPoolExecutor(2) as pool:
        a, b = pool.map(lambda _: send(c, s, "daily", **data), range(2))
    assert a.is_success and b.is_success, (a.text, b.text)
    assert a.json() == b.json()
    lot = a.json()["lot"]
    assert a.json()["closing"] == 96 and a.json()["usable"] == 90
    assert send(c, s, "daily", **dict(data, gross=100)).status_code == 409
    assert send(c, s, "daily", **dict(data, request_id=str(uuid4()))).status_code == 409
    for change in [
        dict(layers=99),
        dict(rejected=100),
        dict(gross=30.5),
        dict(day="2099-01-01"),
    ]:
        assert (
            send(
                c,
                s,
                "daily",
                **dict(dict(data, day="2025-01-02", request_id=str(uuid4())), **change),
            ).status_code
            == 422
        )
    rows = report(c, s)
    assert len(rows["runs"]) == 1 and rows["runs"][0]["free"] == 90
    assert rows["totals"][0]["usable"] == 90
    assert (
        c.post(
            "/v1/lots/" + lot + "/events",
            json=dict(
                occurred=datetime.now(timezone.utc).isoformat(),
                amount=90,
                request_id=str(uuid4()),
                kind="production",
            ),
        ).status_code
        == 409
    )
    assert c.get("/v1/workspace").json()["lots"][0]["available_packs"] == 0
    assert (
        c.post(
            "/v1/lots/" + lot + "/events",
            json=dict(
                occurred=datetime.now(timezone.utc).isoformat(),
                amount=10,
                request_id=str(uuid4()),
                kind="direct_sale",
            ),
        ).status_code
        == 409
    )
    assert c.get("/v1/workspace").json()["lots"][0]["production_status"] == "pending"
    listing = dict(
        lot=lot, price_minor=6000, pack="tray", size=30, until="2099-01-01T00:00:00Z"
    )
    assert send(c, s, "publish", **dict(listing, size=91)).status_code == 409
    assert send(c, s, "publish", **listing).is_success
    assert c.get("/v1/workspace").json()["lots"][0]["available_packs"] == 3
    empty = send(
        c,
        s,
        "daily",
        **dict(data, request_id=str(uuid4()), day="2025-01-02", gross=0, rejected=0),
    )
    assert empty.json()["lot"] is None
    assert len(c.get("/v1/workspace").json()["lots"]) == 1


def test_herds_harvest_and_cash():
    c = client()
    s = farm(c)
    for species in ["cattle", "sheep"]:
        assert (
            send(
                c,
                s,
                "daily",
                day=DAY,
                group_id=group(c, s, species),
                gross="12.5",
                rejected=0.5,
                layers=0,
                feed_kg=5,
            ).json()["usable"]
            == 12
        )
    assert c.post(
        "/v1/forecasts",
        json=dict(
            site=s,
            field="West",
            hectares=2,
            product="MAIZE",
            variety="white",
            planted="2024-11-01",
            amount=6000,
            start="2025-03-01",
            end="2025-04-01",
        ),
    ).is_success
    season = report(c, s)["seasons"][0]["id"]
    payload = dict(
        day="2025-03-05",
        season=season,
        batch="West 1",
        grade="A",
        gross=5000,
        rejected=100,
        moisture=13,
    )
    assert send(c, s, "harvest", **payload).json()["usable"] == 4900
    assert send(c, s, "harvest", **payload).status_code == 409
    assert (
        send(c, s, "harvest", **dict(payload, day="2024-10-01", batch="2")).status_code
        == 422
    )
    for direction, amount in [("income", 20000), ("expense", 8000)]:
        key = str(uuid4())
        for _ in range(2):
            assert send(
                c,
                s,
                "cash",
                day=DAY,
                direction=direction,
                amount_minor=amount,
                category="Example",
                request_id=key,
            ).is_success
    out = report(c, s)
    assert out["cash"]["net"] == 12000 and len(out["cash"]["entries"]) == 2
    assert len(out["runs"]) == 3
    assert {x["product"]: x["usable"] for x in out["totals"]} == {
        "MAIZE": 4900,
        "MILK": 12,
        "WOOL": 12,
    }


def test_worker_scope():
    c = client()
    s = farm(c)
    elsewhere = farm(c)
    g = group(c, s)
    worker = client("buyer")
    data = dict(day=DAY, group_id=g, gross=100, rejected=0, layers=80, feed_kg=10)
    assert send(worker, s, "daily", **data).status_code == 403
    member = worker.get("/v1/workspace").json()["profile"]["id"]
    code = c.post(
        "/v1/team/invite", json=dict(site=s, role="worker", recipient=member)
    ).json()["code"]
    org = worker.post("/v1/team/accept", json=dict(code=code)).json()
    assert worker.post("/v1/account/switch", json=org).is_success
    assert [a["id"] for a in worker.get(BASE + "/sites").json()] == [s]
    assert send(worker, s, "daily", **data).is_success
    assert report(worker, s)["cash"] is None
    assert send(worker, elsewhere, "daily", **data).status_code == 403
    assert (
        send(
            worker,
            s,
            "cash",
            amount_minor=100,
            day=DAY,
            direction="expense",
            category="test",
        ).status_code
        == 403
    )
    assert (
        send(
            worker,
            s,
            "publish",
            lot=report(worker, s)["runs"][0]["lot"],
            size=1,
            pack="each",
            price_minor=50,
            until="2099-01-01T00:00:00Z",
        ).status_code
        == 403
    )
