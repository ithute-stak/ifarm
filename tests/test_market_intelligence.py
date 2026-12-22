from api.market_intelligence import outlook
from test_production import client, farm


def fixture():
    def survey(area, week, price, offered=300, wanted=450):
        return dict(code="EGG", district=area, week=week, price=price, offered=offered,
                    wanted=wanted, sellers=5, buyers=5, private="hidden")
    return dict(
        latest="2026-12-14", productionAllowed=True, districts=["Leribe","Berea","Maseru"],
        products=[dict(code="EGG", name="Chicken eggs", unit="each"),
                  dict(code="MAIZE", name="Maize", unit="kg")],
        market=[survey("Berea","2026-11-23",2.75),survey("Leribe","2026-12-07",1.7),
                survey("Maseru","2026-12-07",6),survey("Leribe","2026-12-14",2),
                survey("Berea","2026-12-14",3.005,500,200)],
        production=[dict(district="Maseru",week="2026-12-14",code="EGG",usable=720)],
        mine=[dict(secret="hidden")],
    )


def test_matched_prices_and_unit_isolation():
    result = outlook(fixture())
    eggs, maize = result["products"]
    first, absent, previous, last = eggs["weeks"]
    assert first["price"] == 2.75
    assert absent["price"] is None and absent["wanted"] is None
    assert previous["change"] is None
    assert last["coverage"] == 2 and last["price"] == 2.5025
    assert last["matched"] == 1 and last["change"] == 0.3
    assert last["offered"] == 800 and last["wanted"] == 650
    assert last["usable"] == 720 and last["production_coverage"] == 1
    leribe, berea, maseru = last["districts"]
    assert leribe["balance"] == 150 and berea["balance"] == -300
    assert berea["change"] is None and "price" not in maseru
    assert maize["weeks"][-1]["coverage"] == 0
    assert "hidden" not in str(result)


def test_buyer_output_and_worker_permissions():
    data = fixture()
    data["productionAllowed"] = False
    assert "usable" not in str(outlook(data))
    owner, worker = client(), client("buyer")
    url = "/v1/market-intelligence"
    assert worker.get(url).json()["productionAllowed"] is False
    code = owner.post("/v1/team/invite", json={"recipient":worker.get("/v1/workspace").json()["profile"]["id"],
        "role":"worker","site":farm(owner)}).json()["code"]
    org = worker.post("/v1/team/accept",json={"code":code}).json()
    assert worker.post("/v1/account/switch",json=org).is_success
    assert worker.get(url).status_code == 403
