"""Explicit local demo fixtures. Generates random access passes, never fixed credentials."""

from hashlib import sha256
from secrets import token_urlsafe
from uuid import uuid4
import os
from sqlalchemy import create_engine, text


def seed():
    if os.getenv("IFARM_DEMO") != "1":
        raise SystemExit("Set IFARM_DEMO=1 only on a disposable installation")
    tokens = {}
    with create_engine(os.environ["MIGRATION_URL"]).begin() as c:
        c.execute(text("SET LOCAL search_path=ifarm,public"))
        for role, name in [("manager", "Lerato Poultry"), ("buyer", "Maputsoe buyer")]:
            key = token_urlsafe(32)
            user = c.scalar(
                text(
                    "INSERT INTO account(issuer,subject) VALUES('local-demo',:id) RETURNING id"
                ),
                dict(id=str(uuid4())),
            )
            org = c.scalar(
                text(
                    "INSERT INTO organisation(name,kind) VALUES(:name,:kind) RETURNING id"
                ),
                dict(name=name, kind=role),
            )
            params = dict(o=org, u=user, r=role, d=sha256(key.encode()).digest())
            c.execute(
                text(
                    "INSERT INTO membership(org_id,account_id,role_code) VALUES(:o,:u,:r)"
                ),
                params,
            )
            c.execute(
                text(
                    "INSERT INTO access_pass VALUES(:d,:u,:o,:r,now()+interval '8 hours',NULL)"
                ),
                params,
            )
            tokens[role] = key
            if role == "manager":
                c.execute(
                    text(
                        "SELECT set_config('app.actor_id',:u,true),set_config('app.org_id',:o,true)"
                    ),
                    dict(u=str(user), o=str(org)),
                )
                site = c.scalar(
                    text(
                        "SELECT register_site('Lerato Poultry','Maputsoe','Leribe',27.91,-28.89,'Maputsoe meeting point',27.9,-28.9)"
                    )
                )
                lot = c.scalar(
                    text(
                        "SELECT start_lot(:site,'EGG','House A','tray',30,6000,now()+interval '24 hours')"
                    ),
                    dict(site=site),
                )
                c.execute(
                    text(
                        "SELECT post_stock(:lot,gen_random_uuid(),'opening',600,now())"
                    ),
                    dict(lot=lot),
                )
    return tokens


if __name__ == "__main__":
    for role, key in seed().items():
        print(role, key)
