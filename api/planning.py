"""One-period production scenarios. All money is in integer lisente."""
import json
from decimal import Decimal, ROUND_CEILING, ROUND_FLOOR, ROUND_HALF_UP
from typing import Annotated, Literal
from uuid import UUID

from fastapi import APIRouter, HTTPException
from pydantic import BaseModel, ConfigDict, Field
from sqlalchemy import text

from api.access import DB

router = APIRouter(prefix="/v1/planning", tags=["Production planning"])
Quantity = Annotated[Decimal, Field(gt=0, le=100000000, decimal_places=4)]
Cost = Annotated[int, Field(strict=True, ge=0, le=10**10)]
BASIS = {"EGG": "laying hen", "MAIZE": "hectare", "CABBAGE": "hectare",
         "MILK": "dairy animal", "WOOL": "sheep"}


class Scenario(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True, allow_inf_nan=False)
    name: str = Field(min_length=1, max_length=80)
    site: UUID
    code: Literal["EGG","MAIZE","CABBAGE","MILK","WOOL"]
    days: int = Field(strict=True, ge=1, le=730)
    target: Quantity
    gross_yield: Quantity
    loss_percent: Decimal = Field(ge=0, le=99, decimal_places=2)
    price: int = Field(strict=True, ge=1, le=10**9)
    cost_per_input: Cost
    fixed: Cost
    transport: Cost


class SaveScenario(Scenario):
    request_id: UUID


def project(s: Scenario):
    whole = s.code in ("EGG", "CABBAGE")
    if whole and s.target != int(s.target):
        raise HTTPException(422, "Enter a whole sales target for individual items.")
    basis = BASIS[s.code]
    step = Decimal("0.01") if basis == "hectare" else Decimal(1)
    unit = Decimal(1) if whole else Decimal("0.0001")
    usable = s.gross_yield * (100 - s.loss_percent) / 100
    scale = (s.target / usable).quantize(step, rounding=ROUND_CEILING)
    if scale > 100000000:
        raise HTTPException(422, "Reduce the target or check the yield.")
    output = (scale * usable).quantize(unit, rounding=ROUND_FLOOR)
    variable = int((scale * s.cost_per_input).to_integral_value(rounding=ROUND_CEILING))
    cost = s.fixed + s.transport + variable
    revenue = int((s.target * s.price).to_integral_value(rounding=ROUND_HALF_UP))
    minimum = int((cost / s.target).to_integral_value(rounding=ROUND_CEILING))
    stressed = min(s.target, (scale * usable * Decimal("0.8")).quantize(unit, rounding=ROUND_FLOOR))
    reduced = int((stressed * s.price * Decimal("0.9")).to_integral_value(rounding=ROUND_HALF_UP))
    if max(revenue, cost, minimum, output) > 9007199254740991:
        raise HTTPException(422, "Check the scale and monetary inputs.")
    return dict(basis=basis, scale=str(scale), output=str(output), surplus=str(output-s.target),
                variable=variable, cost=cost, revenue=revenue, profit=revenue-cost,
                break_even=minimum, downside=reduced-cost, downside_sales=str(stressed))


@router.get("")
def planning(db: DB):
    data = db.scalar(text("SELECT ifarm.planning_book()"))
    book = db.scalar(text("SELECT ifarm.district_book()"))
    data["week"] = book["latest"]
    data["products"] = [dict(p, basis=BASIS[p["code"]]) for p in book["products"] if p["code"] in BASIS]
    data["markets"] = sorted(
        [row for row in book["market"] if row["week"] == book["latest"] and row["gap"] > 0],
        key=lambda row: (-row["gap"], row["district"]),
    )
    return data


@router.post("/preview")
def preview(body: Scenario, db: DB):
    sites = db.scalar(text("SELECT ifarm.planning_book()->'sites'"))
    if not any(site["id"] == str(body.site) for site in sites):
        raise HTTPException(403, "Choose a site in your farm workspace.")
    return project(body)


@router.post("")
def save_scenario(body: SaveScenario, db: DB):
    result = project(body)
    return {"id": db.scalar(text(
        "SELECT ifarm.planning_save(:req,CAST(:inputs AS jsonb),CAST(:result AS jsonb))"),
        {"req":body.request_id, "inputs":body.model_dump_json(exclude={"request_id"}),
         "result":json.dumps(result)}), "result":result}


class BusinessPlan(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)
    request_id: UUID
    scenario: UUID
    objective: str = Field(min_length=1, max_length=400)
    customers: str = Field(min_length=1, max_length=400)
    spending: str = Field(min_length=1, max_length=400)
    risks: str = Field(min_length=1, max_length=400)
    contribution: int = Field(strict=True, ge=0, le=9007199254740991)


@router.get("/business-plans")
def business_plans(db: DB):
    return db.scalar(text("SELECT ifarm.business_list()"))


@router.post("/business-plans")
def create_business_plan(body: BusinessPlan, db: DB):
    return db.scalar(text("SELECT ifarm.business_save(:req,CAST(:inputs AS jsonb))"),
                     {"req": body.request_id, "inputs": body.model_dump_json(exclude={"request_id"})})
