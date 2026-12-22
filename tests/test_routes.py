from uuid import uuid4

import httpx
from test_nearby import client, offer, plans, reserve, search, workspace

from api import routing

visibility = "/v1/pickups/visibility"
trip = "/v1/nearby/trip"


def publish(seller, visible=True):
    pin = workspace(seller)["map_settings"][0]
    data = {"pickup": pin["id"], "revision": pin["revision"], "visible": visible}
    response = seller.post(visibility, json=data)
    assert response.is_success, response.text
    return data


def pins(buyer, pack, **fields):
    r = buyer.post("/v1/nearby/map", json={**search, **fields})
    assert r.is_success, r.text
    return [p for p in r.json()["pins"] if p["pack"] == pack]


def test_map_scope_and_navigation():
    buyer = client("buyer")
    pack = str(uuid4())
    farmer, _ = offer(pack, 15, 27.91)
    assert not pins(buyer, pack)
    settings = publish(farmer)
    assert farmer.post(visibility, json=settings).status_code == 409
    assert client().post(visibility, json=settings).status_code == 403
    assert not pins(farmer, pack)
    assert not pins(buyer, pack, metres=100)
    pin, = pins(buyer, pack)
    assert (pin["lat"], pin["lon"]) == (-28.9, 27.91)
    assert set(pin) == {"offer","lat","lon","area","price","pack","size","unit","available"}
    args = {**search, "offer": pin["offer"]}
    assert buyer.post(trip, json={**args,"packs":16}).status_code == 409
    assert buyer.post(trip, json={**args,"metres":10}).status_code == 409
    assert buyer.post(trip, json=args).is_success
    result = buyer.post("/v1/holds", json={
        "offer":pin["offer"],"request_id":str(uuid4()),"checkout":str(uuid4()),
        "price_minor":6000,"size":30,"packs":15,
    }).json()
    assert not pins(buyer,pack)
    assert "destination" not in workspace(buyer)["orders"][0]
    assert farmer.post("/v1/orders/"+result["order"]+"/confirmed").is_success
    assert workspace(buyer)["orders"][0]["destination"]["lon"] == 27.91
    assert "destination" not in workspace(farmer)["orders"][0]
    publish(farmer,False)
    assert "destination" not in workspace(buyer)["orders"][0]


def test_multiple_pickups(monkeypatch):
    monkeypatch.delenv("IFARM_ROAD_URL",raising=False)
    buyer = client("buyer")
    pack = str(uuid4())
    a, _ = offer(pack,8,27.901,area="A")
    b, _ = offer(pack,7,27.91,area="B")
    publish(a)
    plan, = plans(buyer, pack)
    data = {**search, "token":plan["token"]}
    assert buyer.post(trip,json=data).status_code == 409
    publish(b)
    result = buyer.post(trip,json=data).json()
    assert result["path"][0] == result["path"][-1] == [-28.9,27.9]
    assert [stop[0]["area"] for stop in result["stops"]] == ["A","B"]
    assert 1900 < result["metres"] < 2000 and result["seconds"] is None
    direct = buyer.post(trip,json={**data,"returning":False}).json()
    assert 950 < direct["metres"] < 1000
    road = {**data,"roads":True,"consent":True}
    assert buyer.post(trip,json=road).status_code == 403
    monkeypatch.setenv("IFARM_ROAD_URL","https://routing.invalid")
    calls=[]
    def get(url,**kwargs):
        calls.append(url)
        return httpx.Response(200, request=httpx.Request("GET",url), json={
            "code":"Ok","routes":[{"distance":3500,"duration":600,
            "geometry":{"coordinates":[[27.9,-28.9],[27.901,-28.9],[27.91,-28.9],[27.9,-28.9]]}}]})
    monkeypatch.setattr(routing.httpx,"get",get)
    assert buyer.post(trip,json={**data,"roads":True}).status_code == 403
    assert not calls
    actual=buyer.post(trip,json=road).json()
    assert actual["seconds"]==600 and actual["metres"]==3500
    assert len(calls)==1 and "27.901000,-28.900000" in calls[0]
    assert "28.000000,-29.000000" not in calls[0]
    monkeypatch.setattr(routing.httpx,"get",lambda *a,**k: httpx.Response(
        200,request=httpx.Request("GET",calls[0]),json={"code":"NoRoute"}))
    assert buyer.post(trip,json=road).status_code==502
    publish(b, False)
    assert buyer.post(trip,json=road).status_code==409
    assert reserve(buyer,plan).is_success


def test_group_and_order_stops():
    pins_list=[{"lat":0,"lon":lon} for lon in [-2,1,1,2.5]]
    result=routing.plan_trip((0,0),pins_list,False,False)
    assert len(result["stops"][0])==2
    assert result["path"]==[(0,0),(0,1),(0,2.5),(0,-2)]
