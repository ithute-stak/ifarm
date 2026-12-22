from concurrent.futures import ThreadPoolExecutor
from uuid import uuid4

from test_logistics import book, client, due, listing, order, post, window
from test_manifests import quote, split


def trip():
    buyer, sellers, ids = split()
    carrier = client()
    args = quote(buyer, ids, carrier)
    job = post(buyer, "award", **args).json()["id"]
    return buyer, sellers, ids, carrier, job


def demo(c):
    return book(c)["demo"]


def hold(c, job, amount=97500, **options):
    return post(c, "demo_hold", booking=job, expected=amount, **options)


def test_hold_and_release():
    buyer, sellers, ids, carrier, job = trip()
    preview = demo(buyer)["quotes"][job]
    assert preview["total"] == 97500 and preview["transport"] == 7500
    assert {i["sale"]:i["amount"] for i in preview["items"]} == dict(zip(ids,[48000,42000]))
    assert hold(carrier,job).status_code == 403
    assert hold(buyer,job,97499).status_code == 409
    assert hold(buyer,job,recipient=str(uuid4())).status_code == 422
    key = str(uuid4())
    first = hold(buyer,job,request_id=key)
    assert first.is_success, first.text
    assert hold(buyer,job,request_id=key).json() == first.json()
    assert hold(buyer,job,request_id=key,amount=1).status_code == 409
    assert hold(buyer,job).status_code == 409
    assert demo(client("buyer")) == {"quotes":{}, "payments":{}, "shares":[], "issues":[]}
    for seller, sale, amount in zip(sellers,ids,[48000,42000]):
        view = demo(seller)
        assert not view["payments"] and not view["quotes"]
        share, = view["shares"]
        assert share["sale"] == sale and share["booking"] is None and share["amount"] == amount
        assert seller.post(f"/v1/orders/{sale}/collected").is_success
    assert not buyer.get("/v1/finance").json()["sales"]
    assert buyer.post("/v1/finance",json=dict(action="simulate",sale=ids[0],expected=48000,
        scenario="match",request_id=str(uuid4()))).status_code == 409
    due(job)
    assert post(carrier,"start",booking=job).is_success
    assert post(carrier,"finish",booking=job).status_code == 409
    assert demo(buyer)["payments"][job]["state"] == "held"
    assert post(buyer,"finish",booking=job).is_success
    result = demo(buyer)["payments"][job]
    assert result["state"] == "released" and result["changed_at"]
    assert sum(i["amount"] for i in result["items"]) + result["transport"] == result["total"]
    assert all(demo(s)["shares"][0]["state"] == "released" for s in sellers)
    share, = demo(carrier)["shares"]
    assert share["amount"] == 7500 and share["sale"] is None and share["state"] == "released"
    assert hold(buyer,job,request_id=key).json() == first.json()


def test_partial_collection_review():
    buyer, sellers, ids, _, job = trip()
    assert hold(buyer, job).is_success
    assert sellers[0].post(f"/v1/orders/{ids[0]}/collected").is_success
    assert sellers[1].post(f"/v1/orders/{ids[1]}/cancelled").is_success
    assert demo(buyer)["payments"][job]["state"] == "review"
    assert not buyer.get("/v1/finance").json()["sales"]


def test_single_hold_race_and_refund():
    _, buyer, carrier, _, sale = order()
    v = listing(carrier, 10)
    def accept():
        k = post(buyer,"book",sale=sale,district="Leribe",**window(v)).json()["id"]
        assert post(carrier,"accept",booking=k).is_success
        return k
    job = accept()
    total = demo(buyer)["quotes"][job]["total"]
    with ThreadPoolExecutor(2) as pool:
        codes = list(pool.map(lambda _: hold(buyer,job,total).status_code, range(2)))
    assert sorted(codes) == [200,409]
    assert post(buyer,"cancel",booking=job).is_success
    assert demo(buyer)["payments"][job]["state"] == "refunded"
    assert hold(buyer,accept(),total).is_success


def test_dispute_blocks_release():
    buyer, sellers, ids, _, job = trip()
    assert hold(buyer,job).is_success
    assert sellers[0].post(f"/v1/orders/{ids[0]}/disputed").is_success
    assert demo(buyer)["payments"][job]["state"] == "review"
