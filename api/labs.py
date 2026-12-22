"""Consent-scoped soil reports and independent field advice."""

from datetime import date
from hashlib import sha256
from typing import Annotated, Literal
from uuid import UUID

from fastapi import APIRouter, Body
from pydantic import Field
from sqlalchemy import text

from api.access import DB
from api.health import Command, Name, Notes

router = APIRouter(prefix="/v1/labs", tags=["Soil laboratory"])


class RequestSample(Command):
    action: Literal["request"]
    field: UUID
    revision: int = Field(ge=1, le=2**63 - 1)
    lab: UUID
    adviser: UUID
    consent: Literal[True]


class Change(Command):
    action: Literal["collect", "receive", "withdraw"]
    sample: UUID


class Report(Command):
    action: Literal["report"]
    sample: UUID
    version: int = Field(ge=0, lt=2**31 - 1)
    method: Name
    ph: float = Field(ge=0, le=14)
    organic_matter: float | None = Field(default=None, ge=0, le=100)
    conductivity: float | None = Field(default=None, ge=0, le=100000)


class Advice(Command):
    action: Literal["advise"]
    sample: UUID
    version: int = Field(ge=1, lt=2**31)
    summary: Notes
    review: date


@router.get("")
def book(db: DB):
    return db.scalar(text("SELECT ifarm.soil_book()"))


@router.post("")
def save(
    body: Annotated[
        RequestSample | Change | Report | Advice, Body(discriminator="action")
    ],
    db: DB,
):
    data = body.model_dump_json()
    result = db.scalar(
        text("SELECT ifarm.soil_action(:req,:hash,CAST(:body AS jsonb))"),
        {
            "req": body.request_id,
            "hash": sha256(data.encode()).hexdigest(),
            "body": data,
        },
    )
    return {"sample": result}
