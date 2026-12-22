"""Farm equipment, service records and rental availability."""

from datetime import date
from hashlib import sha256
from typing import Annotated, Literal
from uuid import UUID

from fastapi import APIRouter, Body
from pydantic import Field, StrictBool, model_validator
from sqlalchemy import text

from api.access import DB
from api.health import Command, Name

router = APIRouter(prefix="/v1/machinery", tags=["Machinery"])

Price = Annotated[int, Field(strict=True, ge=0, le=10**11)]


class RegisterMachine(Command):
    action: Literal["register"]
    resource: UUID | None = None
    site: UUID | None = None
    name: Name | None = None
    tag: Name
    day: date
    cost: int = Field(strict=True, gt=0, le=10**11)
    residual: Price
    life: int = Field(strict=True, ge=1, le=600)
    due: date

    @model_validator(mode="after")
    def check_asset(self):
        if self.resource is None:
            if not self.name or not self.site:
                raise ValueError("Choose a site and name")
        elif self.site or self.name:
            raise ValueError("Use the existing equipment details")
        if self.residual > self.cost or self.due < self.day:
            raise ValueError("Invalid valuation or service date")
        return self


class MachineCommand(Command):
    resource: UUID
    revision: int = Field(strict=True, ge=0, le=2147483646)


class PublishMachine(MachineCommand):
    action: Literal["publish"]
    price: int = Field(strict=True, ge=1, le=10**9)


class MachineEvent(MachineCommand):
    action: Literal["use", "breakdown", "repair", "service"]
    day: date
    note: Name
    minutes: int = Field(strict=True, ge=0, le=1440, default=0)
    fuel: int = Field(strict=True, ge=0, le=10000000, default=0)
    due: date | None = None
    paid: Price = 0
    confirmed: StrictBool = False

    @model_validator(mode="after")
    def check_event(self):
        if self.action == "use":
            if not self.minutes:
                raise ValueError("Enter minutes")
        elif self.minutes or self.fuel:
            raise ValueError("Only usage can have hours and fuel")
        if (self.action == "service") != (self.due is not None):
            raise ValueError("Set the next service date when servicing")
        if self.paid and (not self.confirmed or self.action == "breakdown"):
            raise ValueError("Confirm a paid expense")
        return self


@router.get("")
def book(db: DB):
    return db.scalar(text("SELECT ifarm.machinery_book()"))


@router.post("")
def save(
    body: Annotated[
        RegisterMachine | PublishMachine | MachineEvent, Body(discriminator="action")
    ],
    db: DB,
):
    data = body.model_dump_json()
    return {
        "id": db.scalar(
            text("SELECT ifarm.machinery_save(:req,:fingerprint,CAST(:b AS jsonb))"),
            {
                "req": body.request_id,
                "fingerprint": sha256(data.encode()).hexdigest(),
                "b": data,
            },
        )
    }
