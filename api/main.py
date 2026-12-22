"""Pilot endpoints. All tenant data is behind narrowly granted database functions."""

import hashlib
import os
from datetime import date, datetime, timezone
from decimal import Decimal
from typing import Annotated, Literal
from uuid import UUID

from fastapi import Depends, FastAPI, HTTPException
from fastapi.responses import JSONResponse
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from pydantic import AwareDatetime, BaseModel, ConfigDict, Field
from sqlalchemy import Connection, create_engine, text
from sqlalchemy.exc import DBAPIError

app = FastAPI(title="iFarm Lesotho", version="0.1.0")
engine = create_engine(
    os.environ["DATABASE_URL"], pool_pre_ping=True, hide_parameters=True
)
bearer = HTTPBearer()


@app.middleware("http")
async def no_store(request, call_next):
    response = await call_next(request)
    response.headers["Cache-Control"] = "no-store"
    return response


@app.exception_handler(DBAPIError)
async def db_failure(request, exc):
    code = getattr(exc.orig, "sqlstate", "")
    denied = getattr(getattr(exc.orig, "diag", None), "message_primary", "") == "denied"
    if denied:
        return JSONResponse({"detail": "Insufficient workspace permissions."}, 403)
    if code in {"P0001", "23505", "23503", "40001", "40P01"}:
        return JSONResponse(
            {"detail": "Request conflicts with current records. Refresh and review."},
            409,
        )
    if code in {"23514", "22003", "23502"}:
        return JSONResponse({"detail": "Check quantities, references and dates."}, 422)
    return JSONResponse({"detail": "Database operation unavailable."}, 503)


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
Label = Annotated[str, Field(min_length=1, max_length=100)]
Amount = Annotated[Decimal, Field(gt=0, max_digits=18, decimal_places=4)]
Lon = Annotated[float, Field(ge=-180, le=180)]
Lat = Annotated[float, Field(ge=-90, le=90)]


class Input(BaseModel):
    model_config = ConfigDict(
        extra="forbid", str_strip_whitespace=True, allow_inf_nan=False
    )


class Farm(Input):
    name: Label
    village: Label
    district: Label
    lon: Lon
    lat: Lat
    pickup: Label
    pickup_lon: Lon
    pickup_lat: Lat


class Lot(Input):
    site: UUID
    product: Label
    batch: Label
    pack: Label
    size: Amount
    price_minor: int = Field(gt=0, le=10**10)
    until: AwareDatetime


class Movement(Input):
    request_id: UUID
    kind: Literal["opening", "production", "loss", "direct_sale", "use"]
    amount: Amount
    occurred: AwareDatetime


class Forecast(Input):
    site: UUID
    field: Label
    hectares: Amount
    product: Label
    variety: Label
    planted: date
    amount: Amount
    start: date
    end: date


class Search(Input):
    product: Label
    lon: Lon
    lat: Lat
    metres: int = Field(gt=0, le=300000)
    packs: int = Field(gt=0, le=1000000)


class Hold(Input):
    offer: UUID
    packs: int = Field(gt=0, le=1000000)
    price_minor: int = Field(gt=0, le=10**10)
    size: Amount
    request_id: UUID
    checkout: UUID


@app.get("/health")
def health():
    with engine.connect() as c:
        c.execute(text("SELECT id FROM ifarm.product LIMIT 1"))
    return {"status": "ok"}


@app.get("/v1/workspace")
def workspace(db: DB):
    data = db.scalar(text("SELECT ifarm.workspace()"))
    data["products"] = (
        db.execute(text("SELECT code,name,base_unit FROM ifarm.product ORDER BY code"))
        .mappings()
        .all()
    )
    data["districts"] = db.scalars(
        text("SELECT name FROM ifarm.district WHERE country='LS' ORDER BY name")
    ).all()
    return data


@app.post("/v1/farms", status_code=201)
def add_farm(body: Farm, db: DB):
    if (body.lon, body.lat) == (body.pickup_lon, body.pickup_lat):
        raise HTTPException(
            422, "Choose a public meeting point away from the private farm"
        )
    return {
        "site": db.scalar(
            text(
                "SELECT ifarm.register_site(:name,:village,:district,:lon,:lat,:pickup,:pickup_lon,:pickup_lat)"
            ),
            body.model_dump(),
        )
    }


@app.post("/v1/lots", status_code=201)
def create_lot(body: Lot, db: DB):
    return {
        "lot": db.scalar(
            text(
                "SELECT ifarm.start_lot(:site,:product,:batch,:pack,:size,CAST(:price_minor AS bigint),:until)"
            ),
            body.model_dump(),
        )
    }


@app.post("/v1/lots/{lot}/events")
def post_stock(lot: UUID, body: Movement, db: DB):
    if body.occurred > datetime.now(timezone.utc):
        raise HTTPException(422, "Production cannot be dated in the future")
    sign = 1 if body.kind in ("opening", "production") else -1
    params = dict(body.model_dump(), lot=lot, amount=sign * body.amount)
    return {
        "event": db.scalar(
            text("SELECT ifarm.post_stock(:lot,:request_id,:kind,:amount,:occurred)"),
            params,
        )
    }


@app.post("/v1/forecasts", status_code=201)
def forecast(body: Forecast, db: DB):
    return {
        "forecast": db.scalar(
            text(
                "SELECT ifarm.add_forecast(:site,:field,:hectares,:product,:variety,:planted,:amount,:start,:end)"
            ),
            body.model_dump(),
        )
    }


@app.post("/v1/search")
def search(body: Search, db: DB):
    return (
        db.execute(
            text(
                "SELECT * FROM ifarm.nearby(:product,:lon,:lat,CAST(:metres AS integer),CAST(:packs AS integer))"
            ),
            body.model_dump(),
        )
        .mappings()
        .all()
    )


@app.post("/v1/holds")
def reserve(body: Hold, db: DB):
    return {
        "order": db.scalar(
            text(
                "SELECT ifarm.hold_offer(:offer,CAST(:packs AS integer),CAST(:price_minor AS bigint),:size,:request_id,:checkout)"
            ),
            body.model_dump(),
        )
    }


@app.post("/v1/orders/{order}/{state}")
def advance(
    order: UUID,
    state: Literal["confirmed", "cancelled", "collected", "disputed"],
    db: DB,
):
    return {
        "state": db.scalar(
            text("SELECT ifarm.advance_sale(:order,:state)"),
            {"order": order, "state": state},
        )
    }
