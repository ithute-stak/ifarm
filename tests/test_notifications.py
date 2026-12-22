from datetime import timedelta
from uuid import uuid4

from test_escrow import trip, hold
from test_health import setup_case, record, sql, today
from test_nearby import offer, plans, reserve, workspace
from test_production import client, farm
from test_weather import post, day

url = "/v1/notifications"


def inbox(c):
    response = c.get(url)
    assert response.is_success, response.text
    return response.json()


def mark(c, keys):
    r = c.post(url+"/read", json={"items": keys})
    assert r.is_success, r.text
    return r.json()


def messages(c, category):
    return [x for x in inbox(c)["items"] if x["category"] == category]


def test_weather_and_planting_scope():
    owner, worker = client(), client("buyer")
    site, other = farm(owner), farm(owner)
    code = owner.post("/v1/team/invite", json={"recipient":workspace(worker)["profile"]["id"],
        "role":"worker","site":site}).json()["code"]
    org = worker.post("/v1/team/accept",json={"code":code}).json()
    assert worker.post("/v1/account/switch",json=org).is_success
    for s in (site,other):
        assert post(owner,s,"manual",forecast=day()).is_success
    assert owner.post("/v1/forecasts", json={"site":site,"field":"North","hectares":2,
        "product":"MAIZE","variety":"white","planted":str(today+timedelta(days=1)),
        "amount":500,"start":str(today+timedelta(days=91)),"end":str(today+timedelta(days=95))}).is_success
    assert len(messages(owner,"Weather")) == 2
    assert len(messages(owner,"Crops")) == 1
    alert, = inbox(worker)["items"]
    assert alert["category"] == "Weather" and "wind" in alert["message"]
    for _ in range(2):
        assert mark(worker,[alert["item"]])["unread"] == 0
    assert inbox(owner)["unread"] == 3
    assert post(owner,site,"manual",1,forecast=day()).is_success
    assert inbox(worker)["unread"] == 1
    sql("UPDATE ifarm.weather_day SET saved_at=now()-interval '25 hours' WHERE site_id=:s",s=site)
    assert not inbox(worker)["items"]


def test_personal_orders_and_low_stock():
    pack = str(uuid4())
    a,_ = offer(pack,8,27.901)
    b,_ = offer(pack,7,27.915)
    buyer = client("buyer")
    assert not inbox(a)["items"]
    assert reserve(buyer,plans(buyer,pack)[0]).is_success
    assert len(messages(a,"Stock")) == 1
    reservation, = messages(a,"Orders")
    assert "New reservation" in reservation["message"]
    assert len(messages(buyer,"Orders")) == 2
    assert not mark(client("buyer"),[reservation["item"]])["items"]
    assert mark(a,[reservation["item"]])["unread"] == 1
    assert inbox(buyer)["unread"] == 2
    sale = workspace(a)["orders"][0]["id"]
    assert a.post("/v1/orders/"+sale+"/confirmed").is_success
    updated, = messages(a,"Orders")
    assert not updated["seen"] and updated["item"] != reservation["item"]
    assert a.post("/v1/orders/"+sale+"/cancelled").is_success
    assert not messages(a,"Stock")


def test_care_reminder():
    farmer,vet,_,_,ref = setup_case()
    assert record(vet,ref,due=str(today+timedelta(days=2))).is_success
    reminder, = messages(farmer,"Animal care")
    assert "Vaccination" in reminder["message"] and "assessment" not in str(reminder)
    assert not messages(vet,"Animal care")


def test_logistics_and_private_shares():
    buyer, sellers, ids, carrier, job = trip()
    assert messages(carrier,"Transport")
    assert hold(buyer,job).is_success
    alert, = messages(sellers[0],"Payments")
    assert "held" in alert["message"] and ids[1] not in str(alert)
    assert sellers[1].post("/v1/orders/"+ids[1]+"/disputed").is_success
    assert messages(buyer,"Disputes")
    assert not messages(carrier,"Disputes")
    assert "review" in messages(carrier,"Payments")[0]["message"]
    assert buyer.post(url+"/read",json={"items":[]}).status_code == 422
