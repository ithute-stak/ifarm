from concurrent.futures import ThreadPoolExecutor
from uuid import uuid4

from test_disputes import dispatch, setup_trip
from test_logistics import book, client, post
from test_nearby import offer, search

url = "/v1/reviews"


def rate(c, target, **kwargs):
    return c.post(url, json={"request_id": str(uuid4()), "target": target, "kind": "farm",
                             "stars": 4, "quality": 5, "note": "Private test note", **kwargs})


def feedback(c):
    result = c.get(url)
    assert result.is_success, result.text
    return result.json()


def test_verified_farm_feedback():
    pack = str(uuid4())
    seller, _ = offer(pack, 40, 27.901)
    buyer, outsider = client("buyer"), client("buyer")
    def market():
        return outsider.post("/v1/search",json=search).json()
    listing = next(a for a in market() if a["pack_name"] == pack)
    target = listing["offer_id"]
    sale = buyer.post("/v1/holds",json={"offer":target,"request_id":str(uuid4()),
        "checkout":str(uuid4()),"price_minor":6000,"size":30,"packs":15}).json()["order"]
    assert rate(buyer,sale).status_code == 403
    for stage in ("confirmed","collected"):
        assert seller.post(f"/v1/orders/{sale}/{stage}").is_success
    assert rate(seller,sale).status_code == rate(outsider,sale).status_code == 403
    assert rate(buyer,sale,quality=None).status_code == 422
    assert rate(buyer,sale,stars=True).status_code == 422
    assert rate(buyer,sale,stars=6).status_code == 422
    assert rate(buyer,sale,provider=str(uuid4())).status_code == 422
    key = str(uuid4())
    first = rate(buyer,sale,request_id=key)
    assert first.is_success, first.text
    assert rate(buyer,sale,request_id=key).json() == first.json()
    assert rate(buyer,sale,request_id=key,stars=3).status_code == 409
    assert rate(buyer,sale).status_code == 409
    assert not feedback(outsider)
    event, = feedback(seller)
    assert event["received"] and event["note"] == "Private test note"
    row = next(a for a in market() if a["offer_id"] == target)
    assert row["rating"] == {"stars":4,"count":1,"quality":5,"samples":1}
    assert event["note"] not in str(row)


def test_split_order_and_vehicle_feedback():
    buyer, sellers, ids, carrier, job, _ = setup_trip()
    dispatch(sellers,ids,carrier,job)
    assert not feedback(buyer)
    assert rate(buyer,ids[1]).status_code == 403
    args = {"kind":"carrier","quality":None}
    assert rate(buyer,job,**args).status_code == 403
    assert post(buyer,"finish",booking=job).is_success
    assert {r["target"] for r in feedback(buyer)} == {*ids,job}
    assert rate(buyer,job,kind="carrier").status_code == 422
    with ThreadPoolExecutor(2) as pool:
        results = list(pool.map(lambda _:rate(buyer,job,**args).status_code,range(2)))
    assert sorted(results) == [200,409]
    assert rate(buyer,ids[0]).is_success
    assert not feedback(sellers[1])
    assert len(feedback(carrier)) == 1
    vehicle, = [r for r in book(carrier)["resources"] if r["mine"]]
    assert vehicle["rating"] == {"stars":4,"count":1,"quality":None,"samples":0}


def test_review_frozen_during_dispute():
    buyer, sellers, ids, carrier, job, k = setup_trip()
    dispatch(sellers,ids,carrier,job)
    assert post(buyer,"report_issue",escrow=k,reason="damage",details="Two trays damaged").is_success
    assert post(buyer,"finish",booking=job).is_success
    assert not feedback(buyer)
    assert rate(buyer,ids[0]).status_code == 403
    assert rate(buyer,job,kind="carrier",quality=None).status_code == 403
