from datetime import timedelta

import httpx
from test_health import sql, today
from test_production import client, farm

from api import weather

url = "/v1/weather"


def book(c):
    res = c.get(url)
    assert res.is_success, res.text
    return res.json()


def post(c, site, action, rev=0, **args):
    return c.post(url, json={"action": action, "site": site, "revision": rev, **args})


def day(n=0):
    return {
        "day": str(today + timedelta(days=n)),
        "low": 0,
        "high": 35,
        "precipitation": 25,
        "wind": 50,
    }


def test_weather_thresholds():
    c = client()
    s = farm(c)
    assert c.post(
        "/v1/forecasts",
        json={
            "site": s,
            "field": "North",
            "hectares": 2,
            "product": "MAIZE",
            "variety": "white",
            "planted": str(today - timedelta(days=120)),
            "amount": 1000,
            "start": str(today),
            "end": str(today + timedelta(days=3)),
        },
    ).is_success
    for invalid in [day(7), day(-1), {**day(), "low": 40}, {**day(), "wind": -1}]:
        assert post(c, s, "manual", forecast=invalid).status_code == 422
    assert post(c, s, "manual", forecast=day()).is_success
    assert post(c, s, "manual", forecast=day()).status_code == 409
    site = book(c)["sites"][0]
    assert site["harvests"][0]["crop"] == "Maize"
    w = site["days"][0]
    assert len(w["alerts"]) == 4 and not w["seen"]
    assert post(c, s, "seen", 1, forecast=w["id"]).is_success
    assert book(c)["sites"][0]["days"][0]["seen"]
    assert post(c, s, "limits", 1, cold=-2, heat=40, wet=50, wind=50).is_success
    changed = book(c)["sites"][0]["days"][0]
    assert changed["alerts"] == ["Wind"] and not changed["seen"]
    assert post(c, s, "manual", 2, forecast=day()).is_success
    assert post(c, s, "seen", 3, forecast=w["id"]).status_code == 409
    sql(
        "update ifarm.weather_day set saved_at=now()-interval '25 hours' where site_id=:s",
        s=s,
    )
    assert book(c)["sites"][0]["days"][0]["stale"]


def test_weather_scope():
    c = client()
    s = farm(c)
    other = farm(c)
    worker = client("buyer")
    assert worker.get(url).status_code == 403
    assert post(client(), s, "manual", forecast=day()).status_code == 403
    person = worker.get("/v1/workspace").json()["profile"]["id"]
    code = c.post(
        "/v1/team/invite", json={"recipient": person, "role": "worker", "site": s}
    ).json()["code"]
    org = worker.post("/v1/team/accept", json={"code": code}).json()
    assert worker.post("/v1/account/switch", json=org).is_success
    assert post(c, s, "manual", forecast=day()).is_success
    data = book(worker)
    assert [a["id"] for a in data["sites"]] == [s] and not data["edit"]
    key = data["sites"][0]["days"][0]["id"]
    assert post(worker, s, "manual", 1, forecast=day()).status_code == 403
    assert post(worker, other, "seen", forecast=key).status_code == 403
    assert post(worker, s, "seen", 1, forecast=key).is_success
    assert not next(x for x in book(c)["sites"] if x["id"] == s)["days"][0]["seen"]


def test_weather_provider(monkeypatch):
    c = client()
    s = farm(c)
    sql(
        "update ifarm.site set position=ST_SetSRID(ST_MakePoint(27.9265,-28.952),4326)::geography where id=:s",
        s=s,
    )
    calls = []

    def fake(endpoint, params, **kwargs):
        calls.append(params)
        rows = {"time": [day(i)["day"] for i in range(7)]}
        units = {}
        for k, (field, unit) in weather.METRICS.items():
            rows[k] = [day()[field]] * 7
            units[k] = unit
        if len(calls) == 1:
            units["precipitation_sum"] = "inch"
        return httpx.Response(
            200,
            request=httpx.Request("GET", endpoint),
            json={"daily": rows, "daily_units": units},
        )

    monkeypatch.setattr(weather.httpx, "get", fake)
    monkeypatch.setenv("IFARM_OPEN_METEO", "0")
    assert post(c, s, "refresh", consent=True).status_code == 403
    monkeypatch.setenv("IFARM_OPEN_METEO", "1")
    assert post(c, s, "refresh", consent=False).status_code == 403
    assert post(client(), s, "refresh", consent=True).status_code == 403
    assert not calls
    assert post(c, s, "manual", forecast=day()).is_success
    assert post(c, s, "refresh", 1, consent=True).status_code == 502
    assert book(c)["sites"][0]["days"][0]["source"] == "Manual"
    result = post(c, s, "refresh", 1, consent=True)
    assert result.is_success, result.text
    assert (
        len(book(c)["sites"][0]["days"]) == 7
        and calls[-1]["timezone"] == "Africa/Maseru"
    )
    assert calls[-1]["latitude"] == -29.0 and calls[-1]["longitude"] == 27.9
    assert "latitude" not in str(book(c)) and "27.9265" not in str(calls)
    assert post(c, s, "refresh", 2, consent=True).status_code == 429 and len(calls) == 2
