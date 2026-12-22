import io, base64, os
from uuid import uuid4
from datetime import datetime, timedelta, timezone
from concurrent.futures import ThreadPoolExecutor
from sqlalchemy import text, create_engine
from PIL import Image
import pytest
from fastapi.testclient import TestClient
from api.main import app

path = "/v1/livestock"


def user(kind="farmer"):
    c = TestClient(app)
    data = c.post(
        "/v1/auth/register",
        json=dict(
            kind=kind,
            workspace="Test",
            name="Test",
            email=f"{uuid4()}@example.org",
            password=str(uuid4()),
        ),
    ).json()
    c.headers["Authorization"] = "Bearer " + data["token"]
    return c


def send(c, action, **kw):
    return c.post(path, json={"action": action, "request_id": str(uuid4()), **kw})


def create(c, **kwargs):
    values = dict(
        species="cattle",
        breed="Test",
        sex="female",
        day="2020-01-02",
        markings="Grey",
        tag_kind="ear",
        issuer="Pilot",
        tag=str(uuid4()),
        evidence="Test document",
    )
    r = send(c, "register", **dict(values, **kwargs))
    assert r.is_success, r.text
    return r.json()["animal"]


def read(c, a):
    return c.get(path + "/" + a)


def actor(c):
    return c.get("/v1/workspace").json()["profile"]["id"]


def review(deal, person):
    with create_engine(os.environ["MIGRATION_URL"]).begin() as db:
        db.execute(
            text("select ifarm.review_passport(:d,:r,'inspection','receipt')"),
            dict(d=deal, r=person),
        )


def test_passports():
    c = user()
    b = user("buyer")
    tag = str(uuid4())
    a = create(c, tag=tag)
    child = create(c, dam=a, day="2023-01-02")
    assert read(b, a).status_code == 403
    assert read(c, child).json()["parents"][0]["number"] == read(c, a).json()["number"]
    assert (
        send(
            c, "tag", animal=child, issuer="pilot", tag=tag.upper(), tag_kind="ear"
        ).status_code
        == 409
    )
    assert send(
        c, "tag", animal=a, issuer="pilot", tag="RF" + tag, tag_kind="rfid"
    ).is_success
    assert send(c, "weight", animal=a, day="2019-01-01", weight=10).status_code == 422
    assert send(c, "weight", animal=a, day="2023-01-01", weight=200).is_success
    assert send(c, "breeding", animal=a, day="2023-01-02", notes="Birth").is_success
    assert send(c, "photo", animal=a, image="not an image").status_code == 422
    buf = io.BytesIO()
    Image.new("RGB", (800, 600), "blue").save(buf, "PNG")
    assert send(
        c, "photo", animal=a, image=base64.b64encode(buf.getvalue()).decode()
    ).is_success
    detail = read(c, a).json()
    assert len(detail["events"]) == 2 and len(detail["tags"]) == 2
    assert Image.open(io.BytesIO(base64.b64decode(detail["photo"]))).size == (640, 480)
    assert base64.b64decode(detail["qr"]).startswith(b"\x89PNG")
    assert send(b, "flag", animal=a, reason="stolen").status_code == 403
    listing = send(c, "list", animal=a, amount=10000).json()["id"]
    assert send(c, "buy", animal=a, listing=listing, amount=10000).status_code == 403
    assert send(b, "buy", animal=a, listing=listing, amount=99).status_code == 409
    assert send(c, "flag", animal=a, reason="lost").is_success
    assert send(b, "buy", animal=a, listing=listing, amount=10000).status_code == 409
    assert all(l["animal"] != a for l in b.get(path).json()["offers"])


def test_review_and_sale():
    from sqlalchemy.exc import DBAPIError

    c = user()
    buyers = [user("buyer"), user("buyer")]
    reviewer = actor(user())
    a = create(c)
    listing = send(c, "list", animal=a, amount=580000).json()["id"]
    with ThreadPoolExecutor(2) as pool:
        results = list(
            pool.map(
                lambda client: send(
                    client, "buy", animal=a, listing=listing, amount=580000
                ),
                buyers,
            )
        )
    assert sorted(r.status_code for r in results) == [200, 409]
    idx = next(i for i, r in enumerate(results) if r.status_code == 200)
    b = buyers[idx]
    deal = results[idx].json()["id"]
    assert send(c, "confirm", animal=a, deal=deal).is_success
    with pytest.raises(DBAPIError):
        review(deal, reviewer)
    assert send(b, "confirm", animal=a, deal=deal).is_success
    with pytest.raises(DBAPIError):
        review(deal, actor(b))
    assert read(b, a).status_code == 403
    before = read(c, a).json()["number"]
    review(deal, reviewer)
    assert read(c, a).status_code == 403
    detail = read(b, a).json()
    assert detail["number"] == before and len(detail["history"]) == 2


def test_auction():
    seller = user()
    buyer = user("buyer")
    a = create(seller)
    listing = send(
        seller,
        "list",
        animal=a,
        amount=10000,
        step=500,
        closes=(datetime.now(timezone.utc) + timedelta(hours=2)).isoformat(),
    ).json()["id"]
    args = dict(animal=a, listing=listing)
    key = str(uuid4())
    for _ in range(2):
        assert send(buyer, "bid", **args, amount=10000, request_id=key).is_success
    assert send(buyer, "bid", **args, amount=10499).status_code == 409
    assert send(seller, "close", **args).status_code == 409
    assert send(seller, "withdraw", **args).status_code == 409
    with create_engine(os.environ["MIGRATION_URL"]).begin() as db:
        db.execute(
            text(
                "update ifarm.auction set opens_at=now()-interval '2 hours',closes_at=now()-interval '1 hour' where animal_listing_id=:k"
            ),
            {"k": listing},
        )
    assert send(buyer, "bid", **args, amount=20000).status_code == 409
    assert send(seller, "close", **args).is_success
    deal = buyer.get(path).json()["deals"][0]
    assert deal["price"] == 10000
    assert send(seller, "flag", animal=a, reason="stolen").is_success
    assert send(buyer, "confirm", animal=a, deal=deal["id"]).status_code == 403
