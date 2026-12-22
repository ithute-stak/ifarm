from concurrent.futures import ThreadPoolExecutor
from uuid import uuid4

from test_accounting import book as accounts
from test_production import client, farm

url = "/v1/workforce"
month = "2025-03-01"


def book(c, m=month):
    r = c.get(url + "/" + m if m else url)
    assert r.is_success, r.text
    return r.json()


def post(c, op, **kw):
    return c.post(url, json={"action": op, "request_id": str(uuid4()), **kw})


def register(c, **kw):
    data = {
        "farm": book(c)["farms"][0]["id"],
        "number": "A1",
        "name": "Test",
        "job": "Packing",
        "kind": "casual",
        "basis": "hourly",
        "rate": 2000,
        "overtime_rate": 3000,
        "day": month,
    }
    return post(c, "register", **{**data, **kw})


def test_gross_and_single_posting():
    c = client()
    farm(c)
    e = register(c).json()["id"]
    assert register(c, number="a1").status_code == 409
    attendance = {
        "employee": e,
        "day": month,
        "regular": 480,
        "overtime": 90,
        "revision": 0,
    }
    assert post(c, "attendance", **attendance).is_success
    assert post(c, "attendance", **attendance).status_code == 409
    row = book(c)["staff"][0]
    assert row["pay"]["base"] == 16000 and row["pay"]["extra"] == 4500
    issue = {
        "day": month,
        "employee": e,
        "confirmed": True,
        "revision": 1,
        "gross": 20500,
    }
    assert post(c, "issue", **{**issue, "gross": 100}).status_code == 409
    assert post(c, "issue", **{**issue, "confirmed": False}).status_code == 403
    slip = post(c, "issue", **issue).json()["id"]
    assert post(c, "issue", **issue).status_code == 409
    assert post(c, "attendance", **{**attendance, "revision": 1}).status_code == 409
    assert accounts(c, None)["farms"][0]["expenses"] == 0
    today = book(c, None)["today"]
    data = {"slip": slip, "employee": e, "day": today, "confirmed": True}
    assert post(c, "paid", **{**data, "day": month}).status_code == 422
    keys = [str(uuid4()), str(uuid4())]

    def pay(key):
        return post(c, "paid", **data, request_id=key).status_code

    with ThreadPoolExecutor(2) as pool:
        results = list(pool.map(pay, keys))
    assert sorted(results) == [200, 409]
    assert pay(keys[results.index(200)]) == 200
    report = accounts(c, None)["farms"][0]
    assert report["net"] == -20500 and len(report["entries"]) == 1
    assert report["entries"][0]["category"] == "Wages"
    assert book(c)["staff"][0]["pay"]["paid"] == today


def test_contract_window_and_corrections():
    c = client()
    farm(c)
    e = register(
        c,
        day="2025-03-16",
        end="2025-03-31",
        basis="monthly",
        kind="permanent",
        rate=310000,
    ).json()["id"]
    assert not book(c, "2025-04-01")["staff"]
    assert book(c)["staff"][0]["pay"]["base"] == 160000
    data = {"employee": e, "revision": 0, "regular": 300, "overtime": 0, "day": month}
    assert post(c, "attendance", **data).status_code == 422
    data["day"] = "2025-03-16"
    assert post(c, "attendance", **data).is_success
    assert (
        post(
            c, "attendance", **{**data, "revision": 1, "regular": 1440, "overtime": 1}
        ).status_code
        == 422
    )
    assert post(c, "attendance", **{**data, "revision": 1, "overtime": 30}).is_success
    row = book(c)["staff"][0]
    assert len(row["days"]) == 1 and row["pay"]["extra"] == 1500
    assert (
        post(
            c,
            "issue",
            employee=e,
            day="2025-04-01",
            revision=2,
            confirmed=True,
            gross=160000,
        ).status_code
        == 422
    )


def test_staff_scope_and_tasks():
    c = client()
    site = farm(c)
    e = register(c).json()["id"]
    other = client()
    assert not book(other)["staff"]
    assert post(other, "assign", employee=e, day=month, title="Feed").status_code == 403
    for role in ("worker", "manager"):
        m = client("buyer")
        body = {
            "recipient": m.get("/v1/workspace").json()["profile"]["id"],
            "role": role,
        }
        if role == "worker":
            body["site"] = site
        invite = c.post("/v1/team/invite", json=body).json()["code"]
        org = m.post("/v1/team/accept", json={"code": invite}).json()
        assert m.post("/v1/account/switch", json=org).is_success
        if role == "worker":
            assert m.get(url).status_code == 403
            continue
        assert book(m)["staff"][0]["pay"] is None
        assert register(m, number="B2").status_code == 403
        assert (
            post(
                m, "issue", employee=e, day=month, revision=0, gross=500, confirmed=True
            ).status_code
            == 403
        )
        k = post(m, "assign", employee=e, day=month, title="Feed").json()["id"]
        assert post(other, "complete", employee=e, task=k).status_code == 403
        assert post(m, "complete", employee=e, task=k).is_success
        assert book(c)["staff"][0]["tasks"][0]["done"]
