import base64
from concurrent.futures import ThreadPoolExecutor
from io import BytesIO
from uuid import uuid4

from PIL import Image

from test_escrow import demo, hold, trip
from test_health import sql
from test_logistics import client, due, post
from test_passports import actor


def appoint(c):
    sql("insert into ifarm.dispute_reviewer select account_id,org_id,current_date+1 "
        "from ifarm.membership where account_id=:id", id=actor(c))
    return c


def setup_trip():
    buyer, sellers, ids, carrier, job = trip()
    escrow = hold(buyer, job).json()["id"]
    return buyer, sellers, ids, carrier, job, escrow


def issue(c, escrow):
    return next((x for x in demo(c)["issues"] if x["id"] == escrow), None)


def dispatch(sellers, ids, carrier, job):
    for seller, sale in zip(sellers,ids):
        assert seller.post(f"/v1/orders/{sale}/collected").is_success
    due(job)
    assert post(carrier,"start",booking=job).is_success


def decision(case):
    return dict(escrow=case["id"], reason=case["reason"], booking_state=case["booking_state"],
                decision="Confirmed damaged goods", lines=[
                    dict(id=i["id"],refund=0) for i in case["lines"]])


def test_photo_freeze_and_partial_resolution():
    buyer,sellers,ids,carrier,job,k = setup_trip()
    dispatch(sellers,ids,carrier,job)
    reviewer = appoint(client("buyer"))
    appoint(carrier)
    args = dict(escrow=k,reason="damage",details="Two trays damaged")
    assert post(carrier,"report_issue",**args).status_code == 403
    assert post(buyer,"report_issue",photo="AAAA",**args).status_code == 422
    image = BytesIO()
    Image.new("RGB",(12,12),"green").save(image,"PNG")
    key = str(uuid4())
    args.update(photo=base64.b64encode(image.getvalue()).decode(),request_id=key)
    for _ in range(2):
        assert post(buyer,"report_issue",**args).is_success
    assert not issue(carrier,k) and not issue(sellers[0],k)
    url = "/v1/logistics/evidence/"+k
    for c in [carrier,sellers[0],client("buyer")]:
        assert c.get(url).status_code == 403
    data = base64.b64decode(reviewer.get(url).json()["photo"])
    assert Image.open(BytesIO(data)).format == "JPEG"
    assert post(buyer,"finish",booking=job).is_success
    assert demo(buyer)["payments"][job]["state"] == "review"
    case = issue(reviewer,k)
    result = decision(case)
    result["lines"][0]["refund"] = 12000
    for c in (buyer,carrier,sellers[0]):
        assert post(c,"resolve_issue",**result).status_code == 403
    assert post(reviewer,"resolve_issue",**{**result,"lines":result["lines"][:2]}).status_code == 409
    result["lines"][1]["refund"] = 999999
    assert post(reviewer,"resolve_issue",**result).status_code == 409
    result["lines"][1]["refund"] = 0
    second = appoint(client("buyer"))
    with ThreadPoolExecutor(2) as pool:
        codes = list(pool.map(lambda c:post(c,"resolve_issue",**result).status_code,[reviewer,second]))
    assert sorted(codes) == [200,409]
    assert reviewer.get(url).status_code == 403
    assert buyer.get(url).is_success
    assert demo(buyer)["payments"][job]["state"] == "partial"
    assert sum(i["refund"] for i in issue(buyer,k)["lines"]) == 12000
    assert sum(demo(c)["shares"][0]["refund"] for c in sellers+[carrier]) == 12000


def test_auto_review_and_uncollected_refund():
    buyer,sellers,ids,carrier,job,k = setup_trip()
    reviewer = appoint(client("buyer"))
    assert sellers[0].post(f"/v1/orders/{ids[0]}/collected").is_success
    assert sellers[1].post(f"/v1/orders/{ids[1]}/cancelled").is_success
    old = decision(issue(reviewer,k))
    assert post(buyer,"report_issue",escrow=k,reason="missing",details="Second pickup missing").is_success
    assert post(reviewer,"resolve_issue",**old).status_code == 409
    case = issue(reviewer,k)
    result = decision(case)
    assert post(reviewer,"resolve_issue",**result).status_code == 409
    for line, item in zip(result["lines"],case["lines"]):
        line["refund"] = item["amount"]
    assert post(reviewer,"resolve_issue",**result).is_success
    assert demo(buyer)["payments"][job]["state"] == "refunded"
    assert not buyer.get("/v1/finance").json()["sales"]


def test_failed_delivery_and_release():
    buyer,sellers,ids,carrier,job,k = setup_trip()
    reviewer = appoint(client("buyer"))
    dispatch(sellers,ids,carrier,job)
    assert post(buyer,"report_issue",escrow=k,reason="failed_delivery",details="No handover").is_success
    case = issue(reviewer,k)
    result = decision(case)
    result["decision"] = "No delivery. Refund all shares."
    for line, item in zip(result["lines"],case["lines"]):
        line["refund"] = item["amount"]
    assert post(reviewer,"resolve_issue",**result).is_success
    assert post(buyer,"finish",booking=job).status_code == 409
    assert demo(buyer)["payments"][job]["state"] == "refunded"
