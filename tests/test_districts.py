import pytest
from sqlalchemy.exc import DBAPIError
from test_health import actor
from test_insights import query, week
from test_production import client

url = "/v1/districts"


def board(c):
    r = c.get(url)
    assert r.is_success, r.text
    return r.json()


def report(c, **kw):
    return c.post(
        url,
        json={
            "action": "report",
            "code": "EGG",
            "district": "Leribe",
            "amount": 60,
            "week": str(week),
            "consent": True,
            **kw,
        },
    )


def test_controls():
    f, b = client(), client("buyer")
    assert len(board(f)["districts"]) == 10
    assert not board(b)["productionAllowed"]
    assert report(f).status_code == 403
    assert report(b, price_minor=2).status_code == 403
    assert report(b, consent=False).status_code == 403
    assert report(b, amount=1.5).status_code == 403
    assert report(b, week="2020-01-01").status_code == 403
    assert report(b, amount=-1).status_code == 422
    assert report(b, code="MAIZE", amount="5.2").is_success
    assert report(b, code="MAIZE", amount="5.2").status_code == 409
    assert not board(f)["mine"]


def test_survey_release():
    sellers = [client() for _ in range(5)]
    buyers = [client("buyer") for _ in range(5)]
    observer = client()
    candidate = "select count(*) from ifarm.district_candidates where week_start=:w"
    for i, c in enumerate(sellers):
        assert report(c, price_minor=180 + i * 10).is_success
        assert report(
            c, code="MILK", amount=999 if i == 0 else 1, price_minor=200
        ).is_success
    for i, c in enumerate(buyers):
        if i == 4:
            assert query(candidate, w=week) == 0
        assert report(c, amount=90).is_success
        assert report(c, code="MILK").is_success
    assert query(candidate, w=week) == 1
    assert not board(observer)["market"]
    release = "select ifarm.district_publish(district_id,product_id,week_start,:p,reports) from ifarm.district_candidates where week_start=:w"
    with pytest.raises(DBAPIError):
        query(release, p=actor(sellers[0]), w=week)
    assert query(release, p=actor(observer), w=week)
    assert board(observer)["market"] == [
        {
            "district": "Leribe",
            "code": "EGG",
            "week": str(week),
            "offered": 300,
            "wanted": 450,
            "gap": 150,
            "price": 2,
            "buyers": 5,
            "sellers": 5,
        }
    ]
    def market_week():
        response = buyers[0].get("/v1/market-intelligence")
        assert response.is_success, response.text
        assert "mine" not in response.json()
        return next(p for p in response.json()["products"] if p["code"]=="EGG")["weeks"][-1]
    assert market_week()["price"] == 2
    assert market_week()["districts"][0]["balance"] == 150
    k = next(x["id"] for x in board(sellers[0])["mine"] if x["code"] == "EGG")
    body = {"action": "withdraw", "report": k}
    assert observer.post(url, json=body).status_code == 403
    assert sellers[0].post(url, json=body).is_success
    assert not board(observer)["market"]
    assert market_week()["price"] is None
    assert not market_week()["districts"]
    assert report(client(), price_minor=250).is_success
    with pytest.raises(DBAPIError):
        query(release, p=actor(observer), w=week)
    assert not board(observer)["market"]
