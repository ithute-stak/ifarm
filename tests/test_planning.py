from concurrent.futures import ThreadPoolExecutor
from uuid import uuid4

from test_production import client, farm

url = "/v1/planning"


def example(site, **changes):
    return dict(dict(name="Weekly trays",site=site,code="EGG",days=7,target="150",
                     gross_yield="6",loss_percent="10",price=200,cost_per_input=500,
                     fixed=5000,transport=1000),**changes)


def test_projections():
    c = client()
    site = farm(c)
    def preview(**kw):
        return c.post(url+"/preview",json=example(site,**kw))
    eggs = preview().json()
    assert eggs["scale"] == "28" and eggs["output"] == "151" and eggs["surplus"] == "1"
    assert eggs["cost"] == 20000 and eggs["revenue"] == 30000 and eggs["profit"] == 10000
    assert eggs["break_even"] == 134 and eggs["downside"] == 1600
    maize = preview(code="MAIZE",target="1000",gross_yield="3000",cost_per_input=100001).json()
    assert maize["scale"] == "0.38" and maize["variable"] == 38001
    assert maize["break_even"] == 45
    assert preview(code="MILK",target="10.5",gross_yield="5").json()["scale"] == "3"
    assert preview(code="CABBAGE",target="1.5").status_code == 422
    assert preview(loss_percent=100).status_code == 422
    assert preview(gross_yield=0).status_code == 422
    assert preview(price=1).json()["profit"] < 0
    assert preview(price=True).status_code == 422
    assert preview(target=100000000,price=10**9).status_code == 422
    assert not c.get(url).json()["plans"]


def test_plan_scope_and_retries():
    owner, other, buyer = client(), client(), client("buyer")
    site = farm(owner)
    plan = example(site, request_id=str(uuid4()))
    assert buyer.get(url).status_code == 403
    assert other.post(url+"/preview",json=example(site)).status_code == 403
    assert other.post(url,json=plan).status_code == 403
    with ThreadPoolExecutor(2) as pool:
        results = list(pool.map(lambda _:owner.post(url,json=plan), range(2)))
    assert all(r.is_success for r in results)
    assert results[0].json() == results[1].json()
    assert owner.post(url,json={**plan,"price":201}).status_code == 409
    saved, = owner.get(url).json()["plans"]
    assert saved["inputs"]["name"] == "Weekly trays"
    assert saved["result"] == results[0].json()["result"]
    assert not other.get(url).json()["plans"]
    assert not owner.get("/v1/workspace").json()["lots"]
