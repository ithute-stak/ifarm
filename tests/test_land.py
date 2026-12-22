from uuid import uuid4
from base64 import b64encode
from fastapi.testclient import TestClient
from api.main import app


def test_land(monkeypatch, tmp_path):
    monkeypatch.setenv("IFARM_FILES", str(tmp_path))

    def client(kind="farmer"):
        c = TestClient(app)
        result = c.post(
            "/v1/auth/register",
            json=dict(
                name="Field tester",
                kind=kind,
                email=str(uuid4()) + "@example.org",
                password=str(uuid4()),
                workspace="North",
            ),
        )
        c.headers.update({"Authorization": "Bearer " + result.json()["token"]})
        return c

    owner, other, manager = client(), client(), client("buyer")
    for name in ["A", "B"]:
        assert (
            owner.post(
                "/v1/farms",
                json=dict(
                    name=name,
                    district="Leribe",
                    village="Peka",
                    lon=28,
                    lat=-29,
                    pickup="Market",
                    pickup_lon=28.02,
                    pickup_lat=-29,
                ),
            ).status_code
            == 201
        )
    land = owner.get("/v1/land").json()
    assert len(land["sites"]) == 2
    site = land["sites"][0]["id"]
    points = [[28, -29], [28.001, -29], [28.001, -29.001], [28, -29.001]]
    body = dict(name="South", site=site, points=points)
    route = "/v1/land/fields"
    assert other.post(route, json=body).status_code == 403
    assert manager.get("/v1/land").status_code == 403
    for invalid in [
        [points[0], points[2], points[1], points[3]],
        [[1, 1], [2, 1], [2, 2]],
        [[28, 95], [28, -29], [28.1, -28]],
        points[:2],
    ]:
        assert owner.post(route, json=dict(body, points=invalid)).status_code == 422
    mapped = owner.post(route, json=body)
    assert mapped.is_success, mapped.text
    field = mapped.json()["id"]
    assert 1.07 < mapped.json()["hectares"] < 1.09
    edit = dict(body, field=field, revision=1, name="West")
    assert owner.post(route, json=edit).json()["revision"] == 2
    assert owner.post(route, json=edit).status_code == 409
    path = route + "/" + field
    assert other.get(path).status_code == 403
    assert other.get("/v1/land").json()["fields"] == []
    entry = dict(day="2025-01-20", kind="soil", notes="Example", ph=6.2)
    assert other.post(path + "/activities", json=entry).status_code == 403
    assert owner.post(path + "/activities", json=entry).status_code == 201
    assert owner.post(path + "/activities", json=dict(entry, ph=17)).status_code == 422
    assert (
        owner.post(
            path + "/activities",
            json=dict(entry, kind="irrigation", ph=None, litres=400),
        ).status_code
        == 201
    )
    assert len(owner.get(path).json()["entries"]) == 2
    assert (
        owner.post(
            path + "/forecasts",
            json=dict(
                product="MAIZE",
                variety="White",
                planted="2025-01-01",
                amount=100,
                start="2025-04-01",
                end="2025-04-30",
            ),
        ).status_code
        == 201
    )
    assert len(owner.get("/v1/land").json()["fields"]) == 1
    assert owner.get("/v1/workspace").json()["lots"] == []
    payload = dict(
        caption="Example", pdf=b64encode(b"%PDF-1.4\n% demo fixture\n%%EOF").decode()
    )
    assert (
        owner.post(path + "/files", json=dict(payload, pdf="invalid")).status_code
        == 422
    )
    doc = owner.post(path + "/files", json=payload).json()["id"]
    download = path + "/files/" + doc
    assert owner.get(download).json()["pdf"] == payload["pdf"]
    assert other.get(download).status_code == 403
    recipient = manager.get("/v1/workspace").json()["profile"]["id"]
    code = owner.post(
        "/v1/team/invite", json=dict(recipient=recipient, role="manager")
    ).json()["code"]
    org = manager.post("/v1/team/accept", json=dict(code=code)).json()["workspace"]
    assert manager.post("/v1/account/switch", json=dict(workspace=org)).is_success
    assert manager.get(path).json()["files"] == []
    assert manager.get(download).status_code == 403
    assert manager.post(path + "/files", json=payload).status_code == 403
    next(tmp_path.iterdir()).write_bytes(b"test")
    assert owner.get(download).status_code == 409
