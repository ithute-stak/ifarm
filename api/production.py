"""Farm production commands and site-scoped reporting."""

from datetime import date
from decimal import Decimal
from typing import Annotated, Literal
from uuid import UUID

from fastapi import APIRouter, Body, HTTPException
from pydantic import AwareDatetime, BaseModel, ConfigDict, Field, model_validator
from sqlalchemy import text

from api.access import DB

router = APIRouter(prefix="/v1/production", tags=["Production"])
Count = Annotated[int, Field(ge=0, le=100_000_000)]
Quantity = Annotated[Decimal, Field(ge=0, decimal_places=4, max_digits=14)]
Name = Annotated[str, Field(min_length=1, max_length=90)]
Price = Annotated[int, Field(gt=0, le=10**10)]


class Site(BaseModel):
    model_config = ConfigDict(
        extra="forbid", str_strip_whitespace=True, allow_inf_nan=False
    )
    site: UUID


class Report(Site):
    start: date
    end: date


class Command(Site):
    request_id: UUID


class Group(Command):
    action: Literal["group"]
    name: Name
    day: date
    species: Literal["chicken", "cattle", "sheep"]
    count: int = Field(gt=0, le=100_000_000)
    layers: Count = 0

    @model_validator(mode="after")
    def layers_fit(self):
        if self.layers > self.count or self.layers and self.species != "chicken":
            raise ValueError("Invalid layer count")
        return self


class Output(Command):
    day: date
    gross: Quantity
    rejected: Quantity = Decimal(0)

    @model_validator(mode="after")
    def loss_fits(self):
        if self.rejected > self.gross:
            raise ValueError("Loss exceeds production")
        return self


class Daily(Output):
    action: Literal["daily"]
    group_id: UUID
    additions: Count = 0
    departures: Count = 0
    deaths: Count = 0
    layers: Count
    feed_kg: Decimal = Field(ge=0, max_digits=12, decimal_places=3)


class Harvest(Output):
    action: Literal["harvest"]
    season: UUID
    batch: Name
    grade: Name
    moisture: Decimal | None = Field(default=None, ge=0, le=100)
    gross: Decimal = Field(gt=0, decimal_places=4, max_digits=14)


class Cash(Command):
    action: Literal["cash"]
    direction: Literal["income", "expense"]
    day: date
    category: Name
    amount_minor: Price


class Publish(Command):
    action: Literal["publish"]
    lot: UUID
    pack: Name
    size: Decimal = Field(gt=0, decimal_places=4, max_digits=14)
    price_minor: Price
    until: AwareDatetime


@router.get("/sites")
def sites(db: DB):
    return db.scalar(text("SELECT ifarm.production_sites()"))


@router.post("/report")
def report(body: Report, db: DB):
    if not 0 <= (body.end - body.start).days <= 365:
        raise HTTPException(422, "Choose a date range of 1–366 days.")
    return db.scalar(
        text("SELECT ifarm.production_report(:site,:start,:end)"), body.model_dump()
    )


@router.post("")
def produce(
    body: Annotated[
        Group | Daily | Harvest | Cash | Publish, Body(discriminator="action")
    ],
    db: DB,
):
    return db.scalar(
        text("SELECT ifarm.produce(:key,CAST(:body AS jsonb))"),
        dict(key=body.request_id, body=body.model_dump_json(exclude={"request_id"})),
    )
