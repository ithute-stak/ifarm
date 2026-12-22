"""Pilot endpoints. All tenant data is behind narrowly granted database functions."""

from datetime import date, datetime, timezone
from decimal import Decimal
from typing import Annotated, Literal
from uuid import UUID

from fastapi import FastAPI, HTTPException
from fastapi.responses import JSONResponse
from pydantic import AwareDatetime, BaseModel, ConfigDict, Field
from sqlalchemy import text
from sqlalchemy.exc import DBAPIError

from api.access import DB, engine
from api.routing import plan_trip, road_server
from api.identity import router
from api.land import router as land_router
from api.production import router as production_router
from api.passports import router as passport_router
from api.health import router as health_router
from api.pharmacy import router as pharmacy_router
from api.insights import router as insights_router
from api.labs import router as labs_router
from api.cooperatives import router as coop_router
from api.planning import router as planning_router
from api.market_intelligence import router as market_intelligence_router
from api.notifications import router as notification_router
from api.reviews import router as review_router, scores
from api.logistics import router as logistics_router
from api.finance import router as finance_router
from api.weather import router as weather_router
from api.learning import router as learning_router
from api.districts import router as districts_router
from api.accounting import router as accounting_router
from api.workforce import router as workforce_router
from api.machinery import router as machinery_router
from fastapi.exceptions import RequestValidationError

app = FastAPI(title="iFarm Lesotho", version="0.30.0")
app.include_router(router)
app.include_router(land_router)
app.include_router(production_router)
app.include_router(passport_router)
app.include_router(health_router)
app.include_router(pharmacy_router)
app.include_router(insights_router)
app.include_router(labs_router)
app.include_router(coop_router)
app.include_router(logistics_router)
app.include_router(review_router)
app.include_router(notification_router)
app.include_router(market_intelligence_router)
app.include_router(planning_router)
app.include_router(finance_router)
app.include_router(weather_router)
app.include_router(learning_router)
app.include_router(districts_router)
app.include_router(accounting_router)
app.include_router(workforce_router)
app.include_router(machinery_router)


@app.exception_handler(RequestValidationError)
async def invalid(request, exc):
    # Validation errors must not echo secrets or private locations.
    return JSONResponse(
        {"detail": "Check the submitted values and required fields."}, 422
    )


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
    message = getattr(getattr(exc.orig, "diag", None), "message_primary", "")
    if message == "invalid contribution":
        return JSONResponse({"detail": "Contribution cannot exceed the production cost."}, 422)
    if message == "stale map":
        return JSONResponse({"detail": "Refresh before changing pickup visibility."}, 409)
    if request.url.path == "/v1/nearby/reserve" and code == "P0001":
        return JSONResponse(
            {"detail": "This pickup plan changed or was already submitted. Check Orders and search again."},
            409,
        )
    if request.url.path.startswith("/v1/machinery"):
        if message == "machine dates":
            return JSONResponse(
                {
                    "detail": "Enter events in date order through today and choose a later service date."
                },
                422,
            )
        if message == "machine hours":
            return JSONResponse(
                {"detail": "Usage cannot exceed 24 hours per day."}, 422
            )
        if code == "23505":
            return JSONResponse(
                {"detail": "Asset tag, listing name or equipment already registered."},
                409,
            )
        if message in ("stale asset", "machine state"):
            return JSONResponse(
                {"detail": "Refresh and check equipment status before continuing."}, 409
            )
    if request.url.path.startswith("/v1/workforce"):
        errors = {
            "invalid period": "Use the first day of a completed contract month to issue a payslip.",
            "future attendance": "Attendance cannot be recorded in advance.",
            "payment date": "Use a date from issue through today.",
            "contract dates": "Choose a date within the contract.",
        }
        if message in errors:
            return JSONResponse({"detail": errors[message]}, 422)
        if message in ("locked period", "already posted"):
            return JSONResponse(
                {
                    "detail": "Refresh the employee. Hours changed, pay is zero or the record is already final."
                },
                409,
            )
        if code == "23505":
            return JSONResponse(
                {"detail": "Employee number or pay period already recorded."}, 409
            )
    if request.url.path.startswith("/v1/accounting"):
        if message == "future cash":
            return JSONResponse({"detail": "Use the budget for future amounts."}, 422)
        if message == "stale plan":
            return JSONResponse(
                {"detail": "The plan changed. Refresh before editing."}, 409
            )
    if request.url.path.startswith("/v1/weather"):
        if code == "22023":
            return JSONResponse(
                {"detail": "Choose a date in the seven-day forecast window."}, 422
            )
        if message == "recent forecast":
            return JSONResponse(
                {"detail": "Wait 30 minutes between provider updates for this site."},
                429,
            )
        if message == "stale forecast":
            return JSONResponse(
                {"detail": "Refresh weather before updating this site."}, 409
            )
    if request.url.path.startswith("/v1/finance") and (
        code == "23505" or message in {"stage", "sale changed"}
    ):
        return JSONResponse(
            {
                "detail": "Refresh finance and check the current request, sale total or simulation history."
            },
            409,
        )
    if request.url.path.startswith("/v1/logistics"):
        hints = {
            "out of service": "Equipment is out of service.",
            "case changed": "Refresh logistics. Check the case and delivery status.",
            "invalid refund": "Review all shares. Uncollected goods require a full refund.",
            "escrow changed": "Refresh logistics. Check the total, payment history and pickup status.",
            "missing pickups": "Wait for all sellers to confirm collection.",
            "open trip": "An order already has a quote request. Refresh logistics.",
            "invalid stops": "Choose up to 20 different orders.",
            "busy": "This resource is already booked. Choose another time.",
            "stage": "Refresh and check the booking stage, scheduled time and seller handover.",
            "open bookings": "Resolve open bookings before removing this listing.",
            "invalid window": "Select a future window of up to 30 days.",
            "capacity exceeded": "The order exceeds this vehicle’s pack limit.",
            "invalid district": "Select a delivery district.",
        }
        if message in hints:
            return JSONResponse(
                {"detail": hints[message]}, 422 if code == "22023" else 409
            )
    if request.url.path.startswith("/v1/cooperatives"):
        if code == "22023":
            return JSONResponse({"detail": "Choose today or a later deadline."}, 422)
        if message in {"offer unavailable", "mixed packs"}:
            return JSONResponse(
                {
                    "detail": "Refresh and check pack sizes, prices and quantities. No new holds were placed."
                },
                409,
            )
        if message == "round closed":
            return JSONResponse({"detail": "This purchasing round is closed."}, 409)
    if request.url.path.startswith("/v1/labs"):
        if code == "22023":
            return JSONResponse({"detail": "Choose a review date today or later."}, 422)
        if message in {"invalid stage", "stale field"}:
            return JSONResponse(
                {
                    "detail": "Refresh soil tests and check the field, sample stage and report version."
                },
                409,
            )
    if request.url.path.startswith("/v1/pharmacy"):
        if code in {"22023", "23514"}:
            return JSONResponse(
                {"detail": "Check the product, expiry and follow-up date."}, 422
            )
        if code == "23505":
            return JSONResponse(
                {"detail": "Batch or authorisation already exists."}, 409
            )
        if message == "unavailable batch":
            return JSONResponse(
                {"detail": "Check available stock, expiry and quarantine status."}, 409
            )
    if request.url.path.startswith("/v1/health"):
        if code in {"22023", "23514"}:
            return JSONResponse(
                {
                    "detail": "Check district, credential expiry, visit date and follow-up date."
                },
                422,
            )
        if code == "23505":
            return JSONResponse({"detail": "Credential already registered."}, 409)
    if request.url.path.startswith("/v1/livestock") and code == "22023":
        return JSONResponse(
            {
                "detail": "Check birth date, event date, and parent species, sex and age."
            },
            422,
        )
    if request.url.path.startswith("/v1/livestock"):
        hints = {
            "bid rejected": "Refresh the auction and check the minimum bid and closing time.",
            "listing closed": "This listing is unavailable. Refresh livestock.",
            "active bids": "A listing with bids cannot be withdrawn.",
            "transaction pending": "Finish or cancel the current transfer first.",
            "animal on hold": "This passport has a sale restriction.",
            "auction active": "Wait until the auction closes.",
        }
        if message in hints:
            return JSONResponse({"detail": hints[message]}, 409)
        if code == "23505":
            return JSONResponse(
                {"detail": "A tag, listing or request already exists."}, 409
            )
    if request.url.path.startswith("/v1/production"):
        errors = {
            "day already closed": "Enter a day later than the last recorded day.",
            "not eligible": "Check restrictions, valid dates and the available pack size.",
            "key conflict": "This request was already used for different data.",
            "whole units": "Use whole units for eggs and cabbage.",
            "invalid count or date": "Check the start date, deaths, departures and remaining layers.",
            "future day": "Records cannot be dated in the future.",
            "harvest date": "Choose a date within the planting season.",
        }
        if message in errors or code == "23505":
            return JSONResponse(
                {
                    "detail": errors.get(
                        message, "This group name or batch is already recorded."
                    )
                },
                422 if code == "22023" else 409,
            )
    if code in {"P0001", "23505", "23503", "40001", "40P01"}:
        return JSONResponse(
            {"detail": "Request conflicts with current records. Refresh and review."},
            409,
        )
    if code == "22023":
        return JSONResponse(
            {"detail": "Check dates or map a valid boundary within 50 km of the site."},
            422,
        )
    if code in {"23514", "22003", "23502"}:
        return JSONResponse({"detail": "Check quantities, references and dates."}, 422)
    return JSONResponse({"detail": "Database operation unavailable."}, 503)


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


class MapVisibility(Input):
    pickup: UUID
    revision: int = Field(ge=0, strict=True)
    visible: bool = Field(strict=True)


class PickupTrip(Search):
    token: str | None = Field(default=None, pattern=r"^[0-9a-f]{64}$")
    offer: UUID | None = None
    returning: bool = Field(default=True, strict=True)
    roads: bool = Field(default=False, strict=True)
    consent: bool = Field(default=False, strict=True)


class NearbyReservation(Search):
    token: str = Field(pattern=r"^[0-9a-f]{64}$")
    request_id: UUID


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
    if data["orders"]:
        receipts = db.scalar(
            text("SELECT ifarm.nearby_receipts(CAST(:ids AS uuid[]))"),
            {"ids": [UUID(order["id"]) for order in data["orders"]]},
        )
        destinations = db.scalar(
            text("SELECT ifarm.confirmed_pins(CAST(:ids AS uuid[]))"),
            {"ids": [UUID(order["id"]) for order in data["orders"]]},
        )
        for order in data["orders"]:
            if order["id"] in destinations:
                order["destination"] = destinations[order["id"]]
            if order["id"] in receipts:
                order["pickup"] = receipts[order["id"]]
    data["profile"] = db.scalar(text("SELECT ifarm.my_profile()"))
    if (data["profile"] or {}).get("role") == "owner":
        data["map_settings"] = db.scalar(text("SELECT ifarm.pickup_settings()"))
    if (data["profile"] or {}).get("role") == "worker":
        data["lots"] = db.scalar(text("SELECT ifarm.worker_stock()"))
    if data["lots"]:
        measured = dict(db.execute(text("SELECT * FROM ifarm.measured_lots()")).all())
        for item in data["lots"]:
            if UUID(item["id"]) in measured:
                item["production_status"] = measured[UUID(item["id"])]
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
    rows = (
        db.execute(
            text(
                "SELECT * FROM ifarm.nearby(:product,:lon,:lat,CAST(:metres AS integer),CAST(:packs AS integer))"
            ),
            body.model_dump(),
        )
        .mappings()
        .all()
    )

    ratings = scores(db, "offer", (r["offer_id"] for r in rows))
    return [dict(r, rating=ratings.get(str(r["offer_id"]))) for r in rows]


@app.post("/v1/pickups/visibility")
def pickup_visibility(body: MapVisibility, db: DB):
    return {"revision": db.scalar(
        text("SELECT ifarm.pickup_visibility(:pickup,CAST(:revision AS integer),:visible)"),
        body.model_dump(),
    )}


@app.post("/v1/nearby/map")
def pickup_map(body: Search, db: DB):
    pins = db.scalar(
        text("SELECT ifarm.market_pins(CAST(:data AS jsonb),NULL)"),
        {"data": body.model_dump_json()},
    )
    return {"pins": pins, "road_enabled": bool(road_server())}


@app.post("/v1/nearby/trip")
def pickup_trip(body: PickupTrip, db: DB):
    if (body.offer is None) == (body.token is None):
        raise HTTPException(422, "Select one offer or one pickup plan.")
    if body.roads and not body.consent:
        raise HTTPException(403, "Consent is required before sharing the route.")
    params = {"data": body.model_dump_json()}
    if body.token:
        plans = db.scalar(text("SELECT ifarm.nearby_plans(CAST(:data AS jsonb))"), params)
        chosen = next((p for p in plans if p["token"] == body.token), None)
        if not chosen:
            raise HTTPException(409, "Pickup plan changed. Search again.")
        ids = [UUID(line["offer"]) for line in chosen["lines"]]
    else:
        ids = [body.offer]
    pins = db.scalar(
        text("SELECT ifarm.market_pins(CAST(:data AS jsonb),CAST(:ids AS uuid[]))"),
        {**params, "ids": ids},
    )
    if len(pins) != len(ids) or (body.offer and pins[0]["available"] < body.packs):
        raise HTTPException(409, "Some pickups are unavailable or private. Check the offer areas.")
    return plan_trip((body.lat, body.lon), pins, body.returning, body.roads)


@app.post("/v1/nearby/plans")
def nearby_plans(body: Search, db: DB):
    plans = db.scalar(
        text("SELECT ifarm.nearby_plans(CAST(:data AS jsonb))"),
        {"data": body.model_dump_json()},
    )

    ratings = scores(db, "offer", (line["offer"] for p in plans for line in p["lines"]))
    for plan in plans:
        plan["ratings"] = {line["offer"]: ratings.get(line["offer"]) for line in plan["lines"]}
    return plans


@app.post("/v1/nearby/reserve")
def nearby_reserve(body: NearbyReservation, db: DB):
    return db.scalar(
        text("SELECT ifarm.nearby_reserve(CAST(:data AS jsonb))"),
        {"data": body.model_dump_json()},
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
