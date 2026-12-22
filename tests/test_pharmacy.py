import os
from concurrent.futures import ThreadPoolExecutor
from datetime import timedelta
from uuid import uuid4

import pytest
from sqlalchemy import create_engine, text
from sqlalchemy.exc import DBAPIError
from test_health import book, post, record, setup_case, sql, today
from test_passports import read, send

url = "/v1/pharmacy"


def call(c, action, **data):
    return c.post(url, json={"action": action, "request_id": str(uuid4()), **data})


def inventory(c):
    return c.get(url).json()


def receive(v):
    args = {
        "item": inventory(v)["items"][0]["id"],
        "supplier": "Test",
        "code": "ABC",
        "packs": 1,
        "expiry": str(today + timedelta(days=10)),
    }
    assert (
        call(
            v, "receive", **{**args, "expiry": str(today - timedelta(days=1))}
        ).status_code
        == 422
    )
    result = call(v, "receive", **args)
    assert result.is_success, result.text
    assert call(v, "receive", **args).status_code == 409
    return result.json()["id"]


def order(v, batch, r):
    result = call(v, "authorise", batch=batch, referral=r, packs=1)
    assert result.is_success, result.text
    return result.json()["id"]


def test_sale_and_review():
    f, v, b, a, r = setup_case()
    assert inventory(f) == {"enabled": False}
    batch = receive(v)
    k = order(v, batch, r)
    assert call(f, "dispense", order=k, assessment="Test").status_code == 403
    listing = send(f, "list", animal=a, amount=5000).json()["id"]
    deal = send(b, "buy", animal=a, amount=5000, listing=listing).json()["id"]
    assert (
        call(v, "dispense", order=k, assessment="Test", due=str(today)).status_code
        == 422
    )
    assert inventory(v)["batches"][0]["remaining"] == 1
    key = str(uuid4())
    for _ in range(2):
        result = call(v, "dispense", order=k, assessment="Test", request_id=key)
        assert result.is_success, result.text
    assert (
        call(v, "dispense", order=k, assessment="Changed", request_id=key).status_code
        == 409
    )
    assert inventory(v)["batches"][0]["remaining"] == 0
    assert len(inventory(v)["history"]) == 1
    assert "ABC" in book(f)["records"][0]["notes"]
    assert read(f, a).json()["flags"]
    assert send(b, "confirm", animal=a, deal=deal).status_code == 403
    assert send(f, "list", animal=a, amount=5000).status_code == 409
    clearance = "select ifarm.clear_care_hold(q.care_event,r.professional_id,'Test review') from ifarm.clinic_order q join ifarm.referral r on q.referral_id=r.id where q.id=:k"
    with (
        pytest.raises(DBAPIError),
        create_engine(os.environ["DATABASE_URL"]).begin() as db,
    ):
        db.execute(text("select ifarm.clear_care_hold(null,null,null)"))
    sql(clearance, k=k)
    assert send(f, "list", animal=a, amount=5000).is_success


@pytest.mark.parametrize("stop", ["quarantine", "withdraw", "expiry", "cancel"])
def test_block(stop):
    f, v, _, _, r = setup_case()
    batch = receive(v)
    k = order(v, batch, r)
    if stop == "quarantine":
        assert call(v, "quarantine", batch=batch, reason="Test").is_success
    elif stop == "withdraw":
        assert post(f, "withdraw", referral=r).is_success
    elif stop == "expiry":
        sql("update ifarm.clinic_batch set expiry=current_date-2 where id=:b", b=batch)
    else:
        assert call(v, "cancel", order=k).is_success
    assert call(v, "dispense", order=k, assessment="Sample").status_code in (403, 409)
    assert inventory(v)["batches"][0]["remaining"] == 1 and not book(f)["records"]


def test_competing_visits():
    f, v, _, a, r = setup_case()
    other = post(
        f,
        "refer",
        animal=a,
        provider=book(v)["applications"][0]["id"],
        notes="Sample",
        priority="routine",
        consent=True,
    ).json()["id"]
    batch = receive(v)
    orders = [order(v, batch, x) for x in (r, other)]
    with ThreadPoolExecutor(2) as pool:
        results = list(
            pool.map(
                lambda k: call(v, "dispense", order=k, assessment="Test").status_code,
                orders,
            )
        )
    assert sorted(results) == [200, 409]
    assert inventory(v)["batches"][0]["remaining"] == 0
    assert len(book(f)["records"]) == 1


def test_direct_review_hold():
    f, v, _, a, r = setup_case()
    assert send(f, "flag", animal=a, reason="lost").is_success
    assert record(v, r, kind="treatment").is_success
    sql(
        "select ifarm.clear_care_hold(h.care_event,r.professional_id,'Test') from ifarm.health_case h join ifarm.referral r on r.health_case_id=h.id where r.id=:r",
        r=r,
    )
    assert read(f, a).json()["flags"] == ["lost"]


def test_clinic_isolation():
    _, first, _, _, referral = setup_case()
    _, second, _, _, other = setup_case()
    batch = receive(first)
    assert inventory(second)["batches"] == []
    assert call(second, "quarantine", batch=batch, reason="Example").status_code == 403
    assert (
        call(second, "authorise", batch=batch, referral=other, packs=1).status_code
        == 403
    )
    assert (
        call(first, "authorise", batch=batch, referral=other, packs=1).status_code
        == 403
    )
    k = order(first, batch, referral)
    assert call(second, "dispense", order=k, assessment="Sample").status_code == 403
    assert inventory(first)["batches"][0]["remaining"] == 1
