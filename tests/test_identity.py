from datetime import datetime, timezone
from secrets import token_urlsafe
from uuid import uuid4
from fastapi.testclient import TestClient
from api.main import app

c = TestClient(app)


def head(data):
    return {"Authorization": "Bearer " + data["token"]}


def user(kind="farmer"):
    credentials = {
        "email": str(uuid4()) + "@example.org",
        "password": token_urlsafe(24),
    }
    body = dict(**credentials, name="Farm tester", kind=kind, workspace="Pilot")
    result = c.post("/v1/auth/register", json=body)
    assert result.status_code == 201, result.text
    return credentials, result.json()


def view(h):
    r = c.get("/v1/workspace", headers=h)
    assert r.status_code == 200, r.text
    return r.json()


def test_identity():
    creds, reg = user()
    h = head(reg)
    p = view(h)["profile"]
    assert p["role"] == "owner" and p["email"] == creds["email"]
    assert (
        c.post(
            "/v1/auth/register",
            json=dict(**creds, name="Other", workspace="Other", kind="buyer"),
        ).status_code
        == 409
    )
    r = c.post("/v1/auth/login", json=dict(creds, password="private"))
    assert r.status_code == 422 and "private" not in r.text
    assert c.post(
        "/v1/account/profile", json={"name": "Mpho", "locale": "st"}, headers=h
    ).is_success
    assert view(h)["profile"]["locale"] == "st"

    def login():
        return head(c.post("/v1/auth/login", json=creds).json())

    h2 = login()
    assert c.post("/v1/auth/logout", headers=h2).is_success
    assert c.get("/v1/workspace", headers=h2).status_code == 401
    other = login()
    new = token_urlsafe(24)
    changed = c.post(
        "/v1/auth/password",
        headers=h,
        json={"current": creds["password"], "password": new},
    )
    assert changed.is_success, changed.text
    for headers in (h, other):
        assert c.get("/v1/workspace", headers=headers).status_code == 401
    assert c.post("/v1/auth/login", json=creds).status_code == 401
    assert (
        c.post(
            "/v1/auth/recover", json=dict(**creds, recovery_code=reg["recovery_code"])
        ).status_code
        == 401
    )
    reset = dict(**creds, recovery_code=changed.json()["recovery_code"])
    assert c.post("/v1/auth/recover", json=reset).is_success
    assert c.post("/v1/auth/recover", json=reset).status_code == 401
    assert view(login())["profile"]["name"] == "Mpho"


def test_team():
    o = head(user()[1])
    worker = head(user("buyer")[1])
    stranger = head(user("buyer")[1])
    org = view(o)["profile"]["current"]
    recipient = view(worker)["profile"]["id"]

    def post(path, h, **body):
        return c.post("/v1/" + path, headers=h, json=body)

    lots = []
    sites = []
    for i in [1, 2]:
        site = post(
            "farms",
            o,
            name="House " + str(i),
            village="Pilot",
            district="Leribe",
            lon=27.9,
            lat=-28.9,
            pickup="Meeting point",
            pickup_lon=27.91,
            pickup_lat=-28.91,
        ).json()["site"]
        sites.append(site)
        lots.append(
            post(
                "lots",
                o,
                site=site,
                product="EGG",
                batch="Lot" + str(i),
                pack="tray",
                size=30,
                price_minor=6000,
                until="2099-01-01T00:00:00Z",
            ).json()["lot"]
        )
    invitation = dict(recipient=recipient, role="worker", site=sites[0])
    assert post("team/invite", worker, **invitation).status_code == 403
    assert post("account/switch", worker, workspace=org).status_code == 403
    assert post("team/invite", o, recipient=recipient, role="owner").status_code == 422
    old = post("team/invite", o, **invitation).json()
    assert post("team/invite/" + old["id"] + "/remove", o).is_success
    assert post("team/accept", worker, code=old["code"]).status_code == 403
    code = post("team/invite", o, **invitation).json()["code"]
    assert post("team/accept", stranger, code=code).status_code == 403
    assert post("team/accept", worker, code=code).is_success
    assert post("team/accept", worker, code=code).status_code == 403
    assert post("account/switch", worker, workspace=org).is_success
    w = view(worker)
    assert w["profile"]["role"] == "worker" and [r["id"] for r in w["lots"]] == lots[:1]
    assert not w["orders"] and not w["sites"]

    def record(lot, kind):
        return post(
            "lots/" + lot + "/events",
            worker,
            request_id=str(uuid4()),
            kind=kind,
            amount=10,
            occurred=datetime.now(timezone.utc).isoformat(),
        )

    assert record(lots[1], "production").status_code == 403
    assert record(lots[0], "direct_sale").status_code == 403
    assert record(lots[0], "production").is_success
    key = view(o)["profile"]["team"][0]["id"]
    assert post("team/member/" + key + "/remove", stranger).status_code == 403
    assert post("team/member/" + key + "/remove", o).is_success
    assert c.get("/v1/workspace", headers=worker).status_code == 401


def test_rate_limit():
    body = {"email": str(uuid4()) + "@example.org", "password": token_urlsafe(24)}
    for _ in range(10):
        r = c.post("/v1/auth/login", json=body)
        assert r.status_code == 401
    assert c.post("/v1/auth/login", json=body).status_code == 429


def test_manager_and_revoke_all():
    owner = head(user()[1])
    creds, session = user("buyer")
    staff = head(session)
    person = view(staff)["profile"]["id"]

    def post(path, headers, **payload):
        return c.post("/v1/" + path, headers=headers, json=payload)

    invitation = post("team/invite", owner, recipient=person, role="manager").json()
    org = post("team/accept", staff, code=invitation["code"]).json()["workspace"]
    assert post("account/switch", staff, workspace=org).is_success
    assert view(staff)["manager"]
    assert (
        post("team/invite", staff, recipient=person, role="manager").status_code == 403
    )
    assert post(
        "farms",
        staff,
        name="Second farm",
        village="Test",
        district="Leribe",
        lon=28,
        lat=-29,
        pickup="Square",
        pickup_lon=28.1,
        pickup_lat=-29,
    ).is_success
    assert view(owner)["sites"][0]["name"] == "Second farm"
    another = head(c.post("/v1/auth/login", json=creds).json())
    assert post("auth/logout?everywhere=true", staff).is_success
    for h in (staff, another):
        assert c.get("/v1/workspace", headers=h).status_code == 401
