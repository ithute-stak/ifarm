"""Pilot veterinary directory and consent-scoped case review."""

from datetime import date
from hashlib import sha256
from typing import Annotated, Literal
from uuid import UUID

from fastapi import APIRouter, Body
from pydantic import BaseModel, ConfigDict, Field
from sqlalchemy import text

from api.access import DB

router = APIRouter(prefix="/v1/health", tags=["Animal health"])
Name = Annotated[str, Field(min_length=1, max_length=100)]
Notes = Annotated[str, Field(min_length=1, max_length=500)]


class Command(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)
    request_id: UUID


class Apply(Command):
    action: Literal["apply"]
    species: Literal["cattle", "sheep", "goat", "horse", "donkey", "pig", "chicken"]
    name: Name
    district: Name
    issuer: Name
    licence: Name
    evidence: Name
    until: date


class Refer(Command):
    action: Literal["refer"]
    animal: UUID
    provider: UUID
    notes: Notes
    priority: Literal["routine", "urgent"]
    consent: Literal[True]


class Withdraw(Command):
    action: Literal["withdraw"]
    referral: UUID


class Review(Command):
    action: Literal["review"]
    referral: UUID
    assessment: Notes
    kind: Literal["examination", "vaccination", "treatment"]
    record: Notes
    day: date
    due: date | None = None


@router.get("")
def book(db: DB):
    return db.scalar(text("SELECT ifarm.health_book()"))


@router.post("")
def save(
    body: Annotated[Apply | Refer | Withdraw | Review, Body(discriminator="action")],
    db: DB,
):
    data = body.model_dump_json()
    result = db.scalar(
        text("SELECT ifarm.health_action(:req,:fingerprint,CAST(:data AS jsonb))"),
        {
            "req": body.request_id,
            "fingerprint": sha256(data.encode()).hexdigest(),
            "data": data,
        },
    )
    return {"id": result}
