from concurrent.futures import ThreadPoolExecutor
from datetime import timedelta
from uuid import uuid4

from test_health import sql, today
from test_passports import actor
from test_production import client, farm

url = "/v1/labs"


def book(c):
    res = c.get(url)
    assert res.is_success, res.text
    return res.json()


def post(c, action, **kw):
    return c.post(url, json={"request_id": str(uuid4()), "action": action, **kw})


def enrol(c, role):
    sql(
        "insert into ifarm.soil_provider(person,role,title,valid_to,evidence) values(:p,:r,:t,current_date+60,'Sample')",
        p=actor(c),
        r=role,
        t=str(uuid4()),
    )


def setup():
    f, l, v = client(), client("buyer"), client("buyer")
    enrol(l, "lab")
    enrol(v, "adviser")
    s = farm(f)
    result = f.post(
        "/v1/land/fields",
        json={
            "name": "Hidden farm",
            "site": s,
            "points": [[28, -29], [28.001, -29], [28.001, -29.001], [28, -29.001]],
        },
    ).json()
    providers = book(f)["providers"]

    def provider(c):
        import os

        from sqlalchemy import create_engine, text

        with create_engine(os.environ["MIGRATION_URL"]).begin() as db:
            k = str(
                db.scalar(
                    text("select id from ifarm.soil_provider where person=:p"),
                    {"p": actor(c)},
                )
            )
        assert any(p["id"] == k for p in providers)
        return k

    args = {
        "field": result["id"],
        "revision": result["revision"],
        "lab": provider(l),
        "adviser": provider(v),
        "consent": True,
    }
    assert post(f, "request", **{**args, "consent": False}).status_code == 422
    assert post(f, "request", **{**args, "revision": 2}).status_code == 409
    assert post(l, "request", **args).status_code == 403
    key = str(uuid4())
    res = post(f, "request", **args, request_id=key)
    assert res.is_success, res.text
    assert post(f, "request", **args, request_id=key).json() == res.json()
    return f, l, v, res.json()["sample"]


def test_soil_report():
    f, l, v, k = setup()
    stranger = client("buyer")
    enrol(stranger, "lab")
    assert not book(stranger)["cases"] and not book(v)["cases"]
    assert "Hidden farm" not in str(book(l))
    assert post(l, "receive", sample=k).status_code == 409
    assert post(f, "collect", sample=k).is_success
    assert post(stranger, "receive", sample=k).status_code == 403
    assert post(l, "receive", sample=k).is_success
    args = {
        "sample": k,
        "version": 0,
        "method": "Pilot",
        "ph": 6.5,
        "organic_matter": 0,
        "conductivity": 1.2,
    }
    assert post(l, "report", **{**args, "ph": 15}).status_code == 422
    assert post(v, "report", **args).status_code == 403
    with ThreadPoolExecutor(2) as pool:
        results = list(
            pool.map(lambda _: post(l, "report", **args).status_code, range(2))
        )
    assert sorted(results) == [200, 409], results
    assert book(v)["cases"][0]["reports"][0]["values"]["organic_matter"] == 0
    advice = {
        "sample": k,
        "version": 1,
        "summary": "Sample feedback",
        "review": str(today + timedelta(days=5)),
    }
    assert post(l, "advise", **advice).status_code == 403
    assert post(v, "advise", **advice).is_success
    assert "Sample feedback" not in str(book(l))
    assert post(l, "report", **{**args, "version": 1, "ph": 6.7}).is_success
    assert post(v, "advise", **advice).status_code == 409
    reports = book(f)["cases"][0]["reports"]
    assert reports[0]["values"]["ph"] == 6.7 and reports[0]["advice"] is None
    assert reports[1]["advice"]["superseded"]
    assert post(v, "advise", **{**advice, "version": 2}).is_success
    assert post(f, "withdraw", sample=k).is_success
    assert not book(l)["cases"] and not book(v)["cases"]
    assert post(l, "report", **{**args, "version": 2}).status_code == 403
    assert len(book(f)["cases"][0]["reports"]) == 2


def test_soil_expiry():
    f, l, _, k = setup()
    assert post(f, "collect", sample=k).is_success
    sql(
        "update ifarm.consent set expires_at=now()-interval '1 day' where id=(select advice_consent from ifarm.soil_ticket where sample_id=:k)",
        k=k,
    )
    assert not book(l)["cases"]
    assert post(l, "receive", sample=k).status_code == 403
    assert not book(f)["cases"][0]["active"]
