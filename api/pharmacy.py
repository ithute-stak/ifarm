"""Synthetic clinic inventory and single-referral authorisations."""

from datetime import date
from hashlib import sha256
from typing import Annotated, Literal
from uuid import UUID

from fastapi import APIRouter, Body
from pydantic import Field
from sqlalchemy import text

from api.access import DB
from api.health import Command, Name, Notes

router = APIRouter(prefix="/v1/pharmacy", tags=["Clinic pharmacy"])
Count = Annotated[int, Field(gt=0, le=100000, strict=True)]


class Receive(Command):
    action: Literal["receive"]
    item: UUID
    supplier: Name
    code: Name
    expiry: date
    packs: Count


class Quarantine(Command):
    action: Literal["quarantine"]
    batch: UUID
    reason: Name


class Authorise(Command):
    action: Literal["authorise"]
    referral: UUID
    batch: UUID
    packs: Count


class Cancel(Command):
    action: Literal["cancel"]
    order: UUID


class Dispense(Command):
    action: Literal["dispense"]
    order: UUID
    assessment: Notes
    due: date | None = None


@router.get("")
def book(db: DB):
    return db.scalar(text("SELECT ifarm.clinic_book()"))


@router.post("")
def save(
    body: Annotated[
        Receive | Quarantine | Authorise | Cancel | Dispense,
        Body(discriminator="action"),
    ],
    db: DB,
):
    data = body.model_dump_json()
    result = db.scalar(
        text("SELECT ifarm.clinic_action(:req,:fingerprint,CAST(:data AS jsonb))"),
        {
            "req": body.request_id,
            "fingerprint": sha256(data.encode()).hexdigest(),
            "data": data,
        },
    )
    return {"id": result}
