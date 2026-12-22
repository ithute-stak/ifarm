from concurrent.futures import ThreadPoolExecutor
from datetime import date, timedelta
from uuid import uuid4

from test_accounting import book as cash
from test_logistics import book as market
from test_logistics import due, listing, window
from test_logistics import post as rental
from test_production import client, farm

url = "/v1/machinery"


def book(c):
    r = c.get(url)
    assert r.is_success, r.text
    return r.json()


def post(c, action, **kw):
    return c.post(url, json={"action": action, "request_id": str(uuid4()), **kw})


def register(c, **kw):
    return post(
        c,
        "register",
        **{
            "tag": "T1",
            "cost": 1200000,
            "residual": 200000,
            "day": "2020-01-01",
            "life": 12,
            "due": "2021-01-01",
            **kw,
        },
    )


def event(c, k, op, rev, **kw):
    return post(
        c,
        op,
        **{
            "resource": k,
            "day": book(c)["today"],
            "revision": rev,
            "note": "Pilot",
            **kw,
        },
    )


def test_costs():
    c = client()
    site = farm(c)
    k = register(c, site=site, name="Tractor").json()["id"]
    assert not any(r["id"] == k for r in market(c)["resources"])
    a = book(c)["assets"][0]
    assert a["value"] == 200000 and a["depreciation"] == 1000000
    assert not cash(c, None)["farms"][0]["entries"]
    assert register(c, site=site, name="Other", tag="t1").status_code == 409
    assert event(c, k, "use", 0, minutes=90, fuel=5000, paid=2000).status_code == 422
    assert event(
        c, k, "use", 0, minutes=90, fuel=5000, paid=2000, confirmed=True
    ).is_success
    assert event(c, k, "use", 1, minutes=1400).status_code == 422
    tomorrow = str(date.fromisoformat(book(c)["today"]) + timedelta(days=1))
    assert event(c, k, "service", 1, due=book(c)["today"]).status_code == 422
    key = str(uuid4())

    def service(_):
        return event(
            c, k, "service", 1, due=tomorrow, paid=3500, confirmed=True, request_id=key
        ).json()["id"]

    with ThreadPoolExecutor(2) as pool:
        ids = list(pool.map(service, range(2)))
    assert ids[0] == ids[1]
    a = book(c)["assets"][0]
    assert (a["fuel"], a["minutes"], a["paid"], a["due"]) == (5000, 90, 5500, tomorrow)
    assert cash(c, None)["farms"][0]["expenses"] == 5500
    assert post(c, "publish", resource=k, revision=2, price=5500).is_success
    assert any(r["id"] == k for r in market(c)["resources"])
    assert rental(c, "unlist", resource=k).is_success
    assert not book(c)["assets"][0]["listed"]


def test_breakdown_preserves_returns_and_cancellation():
    c, b = client(), client("buyer")
    k = listing(c)
    assert register(c, resource=k).is_success
    assert b.get(url).status_code == 403
    assert event(client(), k, "breakdown", 0).status_code == 403
    job = rental(b, "book", **window(k)).json()["id"]
    assert rental(c, "accept", booking=job).is_success
    due(job)
    assert event(c, k, "breakdown", 0).is_success
    assert not any(r["id"] == k for r in market(b)["resources"])
    assert rental(b, "book", **window(k)).status_code == 409
    assert rental(c, "start", booking=job).status_code == 409
    assert event(c, k, "use", 1, minutes=10).status_code == 409
    assert event(c, k, "repair", 1).is_success
    assert rental(c, "start", booking=job).is_success
    assert event(c, k, "breakdown", 2).is_success
    assert rental(b, "return", booking=job).is_success
    assert rental(c, "finish", booking=job).is_success
    assert event(c, k, "repair", 3).is_success
    job = rental(b, "book", **window(k)).json()["id"]
    assert event(c, k, "breakdown", 4).is_success
    assert rental(c, "accept", booking=job).status_code == 409
    assert rental(b, "cancel", booking=job).is_success


def test_asset_scope():
    c, other = client(), client()
    k = listing(c)
    assert register(other, resource=k).status_code == 403
    assert register(c, resource=listing(c, 5)).status_code == 403
    assert register(c, resource=k, residual=1500000).status_code == 422
    assert register(
        c, resource=k, day=book(c)["today"], due=book(c)["today"]
    ).is_success
    assert book(c)["assets"][0]["value"] == 1200000
    assert not book(other)["assets"]
    assert event(c, k, "use", 0, day="2020-01-01", minutes=30).status_code == 422
