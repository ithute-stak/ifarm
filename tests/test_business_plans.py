from concurrent.futures import ThreadPoolExecutor
from datetime import datetime
from uuid import uuid4
from zoneinfo import ZoneInfo

from test_planning import example, url
from test_production import client, farm, group, send

plans = url + "/business-plans"


def test_private_business_snapshot():
    c, other = client(), client()
    site = farm(c)
    scenario = c.post(url, json=example(site, request_id=str(uuid4()))).json()["id"]
    data = dict(request_id=str(uuid4()), scenario=scenario, contribution=5000,
                objective="Supply five trays", customers="Local shop", spending="Feed", risks="Spare feed")
    assert client("buyer").get(plans).status_code == 403
    assert other.post(plans, json=data).status_code == 403
    for change in [dict(contribution=-1), dict(contribution=20001), dict(requested=1), dict(risks=" ")]:
        assert c.post(plans, json={**data, **change}).status_code == 422
    with ThreadPoolExecutor(2) as pool:
        a, b = pool.map(lambda _: c.post(plans, json=data), range(2))
    assert a.is_success and a.json() == b.json()
    doc = a.json()
    assert doc["requested"] == 15000 and doc["result"]["profit"] == 10000
    assert doc["recorded_days"] == 0 and doc["usable"] is None
    assert c.post(plans, json={**data, "contribution": 0}).status_code == 409
    today = datetime.now(ZoneInfo("Africa/Maseru")).date().isoformat()
    assert send(c, site, "daily", day=today, group_id=group(c, site), gross=93, rejected=3,
                layers=80, feed_kg=10.2, deaths=0, additions=0, departures=0).is_success
    assert c.post(plans, json=data).json() == doc
    assert c.get(plans).json() == [doc]
    assert other.get(plans).json() == []
    new = c.post(plans, json={**data, "request_id": str(uuid4()), "contribution": 20000}).json()
    assert new["requested"] == 0 and new["usable"] == 90 and new["recorded_days"] == 1
