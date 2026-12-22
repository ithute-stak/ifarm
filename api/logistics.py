"""Pilot vehicle dispatch and farm equipment scheduling."""

from hashlib import sha256
from typing import Annotated, Literal
from uuid import UUID

from fastapi import APIRouter, Body
from pydantic import AwareDatetime, Field, model_validator
from sqlalchemy import text

from api.access import DB
from api.health import Command, Name

router = APIRouter(prefix="/v1/logistics", tags=["Logistics"])
Rate = Annotated[int, Field(gt=0, le=10**9, strict=True)]


class Listing(Command):
    action: Literal["list"]
    site: UUID
    kind: Literal["vehicle", "equipment"]
    name: Name
    price: Rate
    capacity: int | None = Field(default=None, ge=1, le=1000000, strict=True)

    @model_validator(mode="after")
    def pack_limit(self):
        if (self.kind == "vehicle") != (self.capacity is not None):
            raise ValueError("Vehicle pack limit required")
        return self


class Unlist(Command):
    action: Literal["unlist"]
    resource: UUID


class Booking(Command):
    action: Literal["book"]
    resource: UUID
    price: Rate
    start: AwareDatetime
    end: AwareDatetime
    sale: UUID | None = None
    district: Name | None = None


class Transition(Command):
    action: Literal["accept", "cancel", "start", "return", "finish"]
    booking: UUID


class FreightInvite(Command):
    action: Literal["invite"]
    vehicles: list[UUID] = Field(min_length=1, max_length=20)
    sale: UUID
    district: Name
    start: AwareDatetime
    end: AwareDatetime


class FreightPrice(Command):
    action: Literal["bid", "award"]
    bid: UUID
    amount: Rate


class FreightWithdraw(Command):
    action: Literal["withdraw_bid"]
    bid: UUID


class FreightClose(Command):
    action: Literal["close_call"]
    call: UUID


@router.get("")
def book(db: DB):
    data = db.scalar(text("SELECT ifarm.logistics_book()"))
    data["calls"] = db.scalar(text("SELECT ifarm.freight_board()"))
    return data


@router.post("")
def save(
    body: Annotated[
        Listing | Unlist | Booking | Transition | FreightInvite | FreightPrice | FreightWithdraw | FreightClose,
        Body(discriminator="action")
    ],
    db: DB,
):
    data = body.model_dump_json()
    statement = (
        "SELECT ifarm.freight_save(:req,:hash,CAST(:body AS jsonb))"
        if isinstance(body, (FreightInvite, FreightPrice, FreightWithdraw, FreightClose))
        else "SELECT ifarm.logistics_action(:req,:hash,CAST(:body AS jsonb))"
    )
    return {
        "id": db.scalar(
            text(statement),
            {
                "req": body.request_id,
                "hash": sha256(data.encode()).hexdigest(),
                "body": data,
            },
        )
    }
