import os
from datetime import datetime, timedelta
from uuid import uuid4
from zoneinfo import ZoneInfo

import pytest
from sqlalchemy import create_engine, text
from sqlalchemy.exc import DBAPIError
from test_passports import actor, create, read, review, send, user

today = datetime.now(ZoneInfo("Africa/Maseru")).date()
url = "/v1/health"


def sql(q, **params):
    with create_engine(os.environ["MIGRATION_URL"]).begin() as db:
        db.execute(text(q), params)


def book(c):
    res = c.get(url)
    assert res.status_code == 200, res.text
    return res.json()


def post(c, op, **kw):
    return c.post(url, json={"action": op, "request_id": str(uuid4()), **kw})


def setup_case():
    farmer, vet, other = user(), user(), user("buyer")
    animal = create(farmer)
    res = post(
        vet,
        "apply",
        species="cattle",
        issuer="Test",
        licence=str(uuid4()),
        name="Test vet",
        district="Leribe",
        evidence="pilot",
        until=str(today + timedelta(days=20)),
    )
    assert res.status_code == 200, res.text
    p = res.json()["id"]
    assert p not in [v["id"] for v in book(farmer)["vets"]]
    verify = "select ifarm.verify_vet(:p,:u)"
    with pytest.raises(DBAPIError):
        sql(verify, p=p, u=actor(vet))
    sql(verify, p=p, u=actor(other))
    assert p in [v["id"] for v in book(farmer)["vets"]]
    args = {
        "animal": animal,
        "provider": p,
        "notes": "Sample observation",
        "priority": "urgent",
        "consent": True,
    }
    assert post(other, "refer", **args).status_code == 403
    assert post(farmer, "refer", **dict(args, consent=False)).status_code == 422
    r = post(farmer, "refer", **args)
    assert r.status_code == 200, r.text
    return farmer, vet, other, animal, r.json()["id"]


def record(c, r, **kwargs):
    body = {
        "referral": r,
        "day": str(today),
        "due": str(today + timedelta(days=30)),
        "assessment": "Private assessment",
        "record": "Sample batch",
        "kind": "vaccination",
    }
    return post(c, "review", **dict(body, **kwargs))


def test_review_privacy():
    f, v, b, a, r = setup_case()
    assert book(v)["inbox"] == [
        {
            "id": r,
            "species": "cattle",
            "notes": "Sample observation",
            "priority": "urgent",
        }
    ]
    assert read(v, a).status_code == 403 and not book(b)["inbox"]
    for c in (f, b):
        assert record(c, r).status_code == 403
    assert record(v, r, due=str(today)).status_code == 422
    key = str(uuid4())
    for _ in range(2):
        assert record(v, r, request_id=key).status_code == 200
    assert record(v, r).status_code == 403 and not book(v)["inbox"]
    assert (
        len(book(f)["records"]) == 1
        and book(f)["cases"][0]["assessment"] == "Private assessment"
    )
    assert read(f, a).json()["events"][0]["notes"] == "Sample batch"
    assert "Private assessment" not in read(f, a).text


@pytest.mark.parametrize("reason", ["withdraw", "expired", "licence", "transfer"])
def test_end_access(reason):
    f, v, b, a, r = setup_case()
    if reason == "withdraw":
        assert post(b, "withdraw", referral=r).status_code == 403
        assert post(f, "withdraw", referral=r).status_code == 200
    elif reason == "expired":
        sql(
            "update ifarm.consent set expires_at=now()-interval '1 day' where id=(select consent_id from ifarm.referral where id=:r)",
            r=r,
        )
    elif reason == "licence":
        sql(
            "update ifarm.professional set valid_to=current_date-1 where id=(select professional_id from ifarm.referral where id=:r)",
            r=r,
        )
    else:
        listing = send(f, "list", animal=a, amount=1000).json()["id"]
        deal = send(b, "buy", listing=listing, animal=a, amount=1000).json()["id"]
        for c in (f, b):
            assert send(c, "confirm", animal=a, deal=deal).is_success
        review(deal, actor(user()))
        assert not book(b)["cases"]
    assert not book(v)["inbox"] and record(v, r).status_code == 403
