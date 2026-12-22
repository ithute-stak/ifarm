from concurrent.futures import ThreadPoolExecutor
from uuid import uuid4

import pytest
from test_health import actor, sql
from test_logistics import order
from test_production import client

url = "/v1/finance"


def post(c, op, **data):
    return c.post(url, json={"action": op, "request_id": str(uuid4()), **data})


def book(c):
    r = c.get(url)
    assert r.is_success, r.text
    return r.json()


def application(kind):
    f, p, outsider = client(), client("buyer"), client("buyer")
    name = str(uuid4())
    sql(
        "insert into ifarm.finance_partner(person,title,kind,valid_to) values(:p,:name,:kind,current_date+50)",
        p=actor(p),
        name=name,
        kind=kind,
    )
    provider = next(x for x in book(f)["partners"] if x["name"] == name)
    args = {
        "kind": kind,
        "partner": provider["id"],
        "purpose": "livestock",
        "amount": 150000,
        "consent": True,
    }
    assert post(f, "submit", **{**args, "consent": False}).status_code == 422
    assert (
        post(
            f, "submit", **{**args, "kind": "insurance" if kind == "loan" else "loan"}
        ).status_code
        == 403
    )
    assert post(outsider, "submit", **args).status_code == 403
    key = str(uuid4())
    res = post(f, "submit", request_id=key, **args)
    assert res.is_success, res.text
    assert post(f, "submit", request_id=key, **args).json() == res.json()
    assert len(book(f)["requests"]) == 1
    return f, p, outsider, res.json()["id"]


@pytest.mark.parametrize("kind", ["loan", "insurance"])
def test_review(kind):
    f, p, b, k = application(kind)
    assert not book(b)["inbox"]
    assert set(book(p)["inbox"][0]) == {
        "id",
        "kind",
        "purpose",
        "amount",
        "state",
        "until",
    }
    assert post(b, "review", referral=k).status_code == 403
    assert post(p, "close", referral=k).status_code == 409
    assert post(p, "review", referral=k).is_success
    assert book(f)["requests"][0]["state"] == "reviewing"
    assert post(p, "close", referral=k).is_success
    assert not book(p)["inbox"]
    assert book(f)["requests"][0]["state"] == "closed"


@pytest.mark.parametrize("withdraw", [True, False])
def test_consent(withdraw):
    f, p, _, k = application("loan")
    if withdraw:
        assert post(f, "withdraw", referral=k).is_success
    else:
        sql(
            "update ifarm.consent set expires_at=now()-interval '1 day' where id=(select consent_id from ifarm.finance_request where id=:k)",
            k=k,
        )
    assert not book(p)["inbox"]
    assert post(p, "review", referral=k).status_code == 403


def test_simulation():
    s, b, other, path, sale = order()
    args = {"sale": sale, "expected": 48000, "scenario": "match"}
    assert post(b, "simulate", **args).status_code == 409
    assert s.post(path + "collected").is_success
    assert post(other, "simulate", **args).status_code == 403
    assert post(s, "simulate", **args).status_code == 403
    assert post(b, "simulate", **{**args, "expected": 1}).status_code == 409
    assert post(b, "simulate", **args, account="forbidden").status_code == 422
    assert post(b, "simulate", **{**args, "scenario": "decline"}).is_success
    assert len(book(b)["sales"]) == 1
    key = str(uuid4())
    response = post(b, "simulate", request_id=key, **{**args, "scenario": "mismatch"})
    assert response.is_success, response.text
    assert (
        post(b, "simulate", request_id=key, **{**args, "scenario": "mismatch"}).json()
        == response.json()
    )
    assert post(b, "simulate", request_id=key, **args).status_code == 409
    assert not book(b)["sales"]
    assert not book(other)["history"]
    pid = response.json()["id"]
    assert post(b, "reconcile", payment=pid).status_code == 403
    assert post(s, "reconcile", payment=pid).is_success
    current = book(s)["history"][0]
    assert (
        current["reviewed"]
        and current["variance"] == 1
        and current["state"] == "discrepancy"
    )
    assert post(b, "simulate", **args).status_code == 409
    assert s.get("/v1/workspace").json()["orders"][0]["state"] == "collected"


def test_concurrent_match():
    s, b, _, path, sale = order()
    assert s.post(path + "collected").is_success
    with ThreadPoolExecutor(2) as pool:
        codes = list(
            pool.map(
                lambda _: (
                    post(
                        b, "simulate", sale=sale, expected=48000, scenario="match"
                    ).status_code
                ),
                range(2),
            )
        )
    assert sorted(codes) == [200, 409]
    assert len(book(s)["history"]) == 1
    assert book(s)["history"][0]["variance"] == 0
