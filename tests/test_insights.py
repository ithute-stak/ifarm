import os
from datetime import datetime, timedelta
from zoneinfo import ZoneInfo

import pytest
from sqlalchemy import create_engine, text
from sqlalchemy.exc import DBAPIError
from test_production import client, farm, group, send

today = datetime.now(ZoneInfo("Africa/Maseru")).date()
week = today - timedelta(days=today.weekday() + 7)
url = "/v1/insights"


def board(c):
    r = c.get(url)
    assert r.is_success, r.text
    return r.json()


def choice(c, grant=True, revision=0):
    return c.post(url + "/consent", json={"opt_in": grant, "revision": revision})


def daily(c, s, g, d, n=60):
    result = send(
        c, s, "daily", day=str(d), group_id=g, gross=n, rejected=2, layers=80, feed_kg=5
    )
    assert result.is_success, result.text


def query(q, **args):
    with create_engine(os.environ["MIGRATION_URL"]).begin() as db:
        return db.scalar(text(q), args)


def test_baseline():
    c = client()
    s = farm(c)
    g = group(c, s)
    for i in range(7, 1, -1):
        daily(c, s, g, today - timedelta(days=i))
    assert board(c)["outlook"][0]["estimate"] is None
    daily(c, s, g, today - timedelta(days=1))
    daily(c, s, g, today, 80)
    result = board(c)
    assert result["outlook"][0]["estimate"] == 406
    assert result["weeks"][0]["gross"] == 420 and result["weeks"][0]["rejected"] == 14
    assert result["until"] is None
    assert c.post(
        "/v1/forecasts",
        json={
            "site": s,
            "field": "West",
            "hectares": 2,
            "product": "MAIZE",
            "variety": "white",
            "planted": str(today),
            "amount": 6000,
            "start": str(today + timedelta(days=60)),
            "end": str(today + timedelta(days=80)),
        },
    ).is_success
    assert board(c)["crops"][0]["amount"] == 6000
    assert not board(client())["weeks"]
    buyer = client("buyer")
    assert buyer.get(url).status_code == 403 and choice(buyer).status_code == 403
    member = buyer.get("/v1/workspace").json()["profile"]["id"]
    invite = c.post(
        "/v1/team/invite", json={"recipient": member, "role": "manager"}
    ).json()["code"]
    org = buyer.post("/v1/team/accept", json={"code": invite}).json()
    assert buyer.post("/v1/account/switch", json=org).is_success
    assert not board(buyer)["can_edit"] and choice(buyer).status_code == 403


def test_district_review():
    people = [client() for _ in range(5)]
    for i, c in enumerate(people):
        s = farm(c)
        daily(c, s, group(c, s), week)
        # All five report milk, but one contributor dominates that cell.
        assert send(
            c,
            s,
            "daily",
            day=str(week),
            group_id=group(c, s, "cattle"),
            gross=100 if i == 0 else 10,
            rejected=0,
            layers=0,
            feed_kg=5,
        ).is_success
        if i < 4:
            assert choice(c).is_success
    more = farm(people[0])
    daily(people[0], more, group(people[0], more), week, 12)
    capture = "select ifarm.rit_capture()"
    assert query(capture) == 0
    assert choice(people[4]).is_success
    assert query(capture) == 1 and query(capture) == 0
    observer = client()
    assert not board(observer)["districts"]
    release = "select ifarm.rit_release((select id from ifarm.rit_week where week_start=:day limit 1),:person)"
    with pytest.raises(DBAPIError):
        query(
            release,
            day=week,
            person=people[0].get("/v1/workspace").json()["profile"]["id"],
        )
    query(
        release, day=week, person=observer.get("/v1/workspace").json()["profile"]["id"]
    )
    data = board(observer)["districts"]
    assert observer.get("/v1/districts").json()["production"][0]["usable"] == 300
    assert not client("buyer").get("/v1/districts").json()["production"]
    assert data == [
        {
            "district": "Leribe",
            "product": "Chicken eggs",
            "unit": "each",
            "start": str(week),
            "usable": 300,
            "contributors": 5,
            "method": "rit-weekly-v1",
        }
    ]
    assert choice(people[0], False, 1).is_success
    assert not observer.get("/v1/districts").json()["production"]
    assert choice(people[0], True, 0).status_code == 409
    assert not board(observer)["districts"]
    assert choice(people[0], True, 2).is_success
    assert query(capture) == 0 and not board(observer)["districts"]
    assert board(people[0])["weeks"]


def test_expiry_and_operator_permissions():
    owner = client()
    assert choice(owner).is_success
    person = owner.get("/v1/workspace").json()["profile"]["id"]
    assert board(owner)["until"]
    query(
        "update ifarm.consent set expires_at=now()-interval '1 minute' where account_id=:person returning id",
        person=person,
    )
    assert board(owner)["until"] is None
    with (
        pytest.raises(DBAPIError),
        create_engine(os.environ["DATABASE_URL"]).begin() as db,
    ):
        db.execute(text("select ifarm.rit_capture()"))
