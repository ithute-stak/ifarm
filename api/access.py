import hashlib
import os
from typing import Annotated
from fastapi import Depends, HTTPException
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from sqlalchemy import Connection, create_engine, text

engine = create_engine(
    os.environ["DATABASE_URL"], pool_pre_ping=True, hide_parameters=True
)
bearer = HTTPBearer()


def session(auth: HTTPAuthorizationCredentials = Depends(bearer)):
    digest = hashlib.sha256(auth.credentials.encode()).digest()
    with engine.begin() as conn:
        identity = conn.execute(
            text("SELECT * FROM ifarm.authenticate(:d)"), {"d": digest}
        ).first()
        if not identity:
            raise HTTPException(401, "Pass expired or invalid")
        conn.execute(
            text(
                "SELECT set_config('app.actor_id',:u,true),set_config('app.org_id',:o,true)"
            ),
            {"u": str(identity.person), "o": str(identity.tenant)},
        )

        yield conn


DB = Annotated[Connection, Depends(session, scope="function")]
