"""Local finance enquiries and simulated payment reconciliation only."""

from hashlib import sha256
from typing import Annotated, Literal
from uuid import UUID

from fastapi import APIRouter, Body
from pydantic import Field, StrictBool, model_validator
from sqlalchemy import text

from api.access import DB
from api.health import Command

router = APIRouter(prefix="/v1/finance", tags=["Finance pilot"])


class Submit(Command):
    action: Literal["submit"]
    partner: UUID
    kind: Literal["loan", "insurance"]
    purpose: Literal["crops", "livestock", "equipment", "inputs"]
    amount: int = Field(gt=0, le=10**11, strict=True)
    consent: StrictBool

    @model_validator(mode="after")
    def check_consent(self):
        if not self.consent:
            raise ValueError("Explicit consent required")
        return self


class Referral(Command):
    action: Literal["withdraw", "review", "close"]
    referral: UUID


class Simulation(Command):
    action: Literal["simulate"]
    sale: UUID
    expected: int = Field(gt=0, le=9007199254740990, strict=True)
    scenario: Literal["match", "mismatch", "decline"]


class Review(Command):
    action: Literal["reconcile"]
    payment: UUID


@router.get("")
def book(db: DB):
    return db.scalar(text("SELECT ifarm.finance_book()"))


@router.post("")
def save(
    body: Annotated[
        Submit | Referral | Simulation | Review, Body(discriminator="action")
    ],
    db: DB,
):
    data = body.model_dump_json()
    return {
        "id": db.scalar(
            text("SELECT ifarm.finance_action(:req,:hash,CAST(:body AS jsonb))"),
            {
                "req": body.request_id,
                "hash": sha256(data.encode()).hexdigest(),
                "body": data,
            },
        )
    }
