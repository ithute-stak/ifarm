"""Cooperative membership, demand pooling and all-or-nothing reservations."""

from datetime import date
from decimal import Decimal
from hashlib import sha256
from typing import Annotated, Literal
from uuid import UUID

from fastapi import APIRouter, Body
from pydantic import BaseModel, ConfigDict, Field, model_validator
from sqlalchemy import text

from api.access import DB
from api.health import Command, Name

router = APIRouter(prefix="/v1/cooperatives", tags=["Cooperatives"])


class Create(Command):
    action: Literal["create"]
    title: Name


class Group(Command):
    group: UUID


class Membership(Group):
    action: Literal["apply", "leave"]


class Decision(Group):
    action: Literal["accept", "decline"]
    application: UUID


class Share(Group):
    action: Literal["share", "unshare"]
    offer: UUID


class Open(Group):
    action: Literal["open"]
    item: Name
    unit: Name
    deadline: date


class Pledge(Group):
    action: Literal["pledge"]
    round: UUID
    amount: int = Field(ge=0, le=1000000, strict=True)


class Close(Group):
    action: Literal["close"]
    round: UUID


class Line(BaseModel):
    model_config = ConfigDict(extra="forbid", allow_inf_nan=False)
    offer: UUID
    packs: int = Field(gt=0, le=1000000, strict=True)
    price: int = Field(gt=0, le=10**10, strict=True)
    size: Decimal = Field(gt=0, max_digits=18, decimal_places=4)


class Checkout(Group):
    action: Literal["checkout"]
    lines: list[Line] = Field(min_length=1, max_length=50)

    @model_validator(mode="after")
    def unique_offers(self):
        if len({line.offer for line in self.lines}) != len(self.lines):
            raise ValueError("Choose each offer once")
        return self


@router.get("")
def book(db: DB):
    return db.scalar(text("SELECT ifarm.coop_book()"))


@router.post("")
def save(
    body: Annotated[
        Create | Membership | Decision | Share | Open | Pledge | Close | Checkout,
        Body(discriminator="action"),
    ],
    db: DB,
):
    data = body.model_dump_json()
    return db.scalar(
        text("SELECT ifarm.coop_action(:req,:hash,CAST(:body AS jsonb))"),
        {
            "req": body.request_id,
            "hash": sha256(data.encode()).hexdigest(),
            "body": data,
        },
    )
