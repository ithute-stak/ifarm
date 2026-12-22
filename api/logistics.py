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
    additional_sales: list[UUID] = Field(default_factory=list, max_length=19)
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


class DemoHold(Command):
    action: Literal["demo_hold"]
    booking: UUID
    expected: int = Field(gt=0, le=9007199254740990, strict=True)


@router.get("")
def book(db: DB):
    data, calls, manifests, demo = db.execute(text(
        "SELECT ifarm.logistics_book(), ifarm.freight_board(), ifarm.manifests(), ifarm.demo_book()"
    )).one()
    data["calls"] = calls
    data["demo"] = demo
    reserved = set()
    for entry in calls + data["bookings"]:
        stops = manifests.get(entry["id"])
        if not stops:
            continue
        entry["stops"] = stops
        entry["packs"] = sum(stop["packs"] for stop in stops)
        if "state" in entry:
            entry["collected"] = all(stop["state"] == "collected" for stop in stops)
            if entry["state"] != "cancelled":
                reserved.update(stop["sale"] for stop in stops)
    data["sales"] = [s for s in data["sales"] if s["id"] not in reserved]
    return data


@router.post("")
def save(
    body: Annotated[
        Listing | Unlist | Booking | Transition | FreightInvite | FreightPrice | FreightWithdraw | FreightClose | DemoHold,
        Body(discriminator="action")
    ],
    db: DB,
):
    # Preserve the original single-order replay fingerprint.
    omit = {"additional_sales"} if isinstance(body, FreightInvite) and not body.additional_sales else set()
    data = body.model_dump_json(exclude=omit)
    statement = (
        "SELECT ifarm.freight_save(:req,:hash,CAST(:body AS jsonb))"
        if isinstance(body, (FreightInvite, FreightPrice, FreightWithdraw, FreightClose))
        else "SELECT ifarm.logistics_action(:req,:hash,CAST(:body AS jsonb))"
    )
    if isinstance(body, DemoHold):
        statement = "SELECT ifarm.demo_hold(:req,:hash,CAST(:body AS jsonb))"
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
