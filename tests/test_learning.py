from concurrent.futures import ThreadPoolExecutor
from uuid import uuid4

from test_health import actor, sql
from test_production import client

url = "/v1/learning"


def post(c, action, **data):
    return c.post(url, json={"action": action, "request_id": str(uuid4()), **data})


def book(c):
    r = c.get(url)
    assert r.is_success, r.text
    return r.json()


def test_guides():
    f = client()

    def eggs(c):
        return next(x for x in book(c)["lessons"] if x["code"] == "eggs")

    assert set(eggs(f)["content"]) == {"en", "st"} and "correct" not in eggs(f)
    assert post(f, "quiz", lesson="eggs", choice=0).json()["result"] is False
    assert not eggs(f)["complete"]
    assert post(f, "quiz", lesson="eggs", choice=1).json()["result"] is True
    assert post(f, "bookmark", lesson="eggs", saved=True).is_success
    assert eggs(f)["saved"] and eggs(f)["complete"]
    assert not eggs(client())["saved"]
    assert post(f, "bookmark", lesson="missing", saved=True).status_code == 403
    assert post(f, "quiz", lesson="eggs", choice=True).status_code == 422


def setup_question():
    f, a = client(), client("buyer")
    key = str(uuid4())
    sql(
        "insert into ifarm.soil_provider(id,person,title,role,evidence,valid_to) values(:k,:u,:t,'adviser','pilot',current_date+10)",
        k=key,
        u=actor(a),
        t=key,
    )
    data = {
        "lesson": "maize",
        "message": "Which weight?",
        "language": "en",
        "adviser": key,
        "consent": True,
        "request_id": str(uuid4()),
    }
    assert post(f, "ask", **data).status_code == 403
    sql("update ifarm.soil_provider set extension_enabled=true where id=:k", k=key)
    assert post(f, "ask", **{**data, "consent": False}).status_code == 403
    ticket = post(f, "ask", **data).json()["result"]
    assert post(f, "ask", **data).json()["result"] == ticket
    assert len(book(a)["inbox"]) == 1
    assert set(book(a)["inbox"][0]) == {"id", "lesson", "language", "until", "message"}
    return f, a, ticket


def test_extension():
    f, a, k = setup_question()
    other = client()
    assert not book(other)["inbox"] and not book(other)["mine"]
    assert post(other, "answer", ticket=k, message="No").status_code == 403
    assert post(other, "withdraw", ticket=k).status_code == 403
    with ThreadPoolExecutor(2) as pool:
        results = list(
            pool.map(
                lambda v: post(a, "answer", ticket=k, message=v).status_code,
                ["First", "Second"],
            )
        )
    assert sorted(results) == [200, 403]
    assert book(f)["mine"][0]["answer"] in ("First", "Second")
    assert not book(a)["inbox"]


def test_withdraw_and_expire():
    f, a, k = setup_question()
    assert post(f, "withdraw", ticket=k).is_success
    assert book(f)["mine"][0]["state"] == "Withdrawn"
    assert not book(a)["inbox"]
    assert post(a, "answer", ticket=k, message="Late").status_code == 403
    f, a, k = setup_question()
    sql(
        "update ifarm.consent set expires_at=now()-interval '1 second' where purpose=:p",
        p="learning:" + k,
    )
    assert book(f)["mine"][0]["state"] == "Expired"
    assert not book(a)["inbox"]
    assert post(a, "answer", ticket=k, message="Late").status_code == 403
