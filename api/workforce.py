"""Farm employment, time records and owner-approved gross wage slips."""

from datetime import date
from hashlib import sha256
from typing import Annotated, Literal
from uuid import UUID

from fastapi import APIRouter, Body
from pydantic import Field, StrictBool, model_validator
from sqlalchemy import text

from api.access import DB
from api.health import Command, Name

router = APIRouter(prefix="/v1/workforce", tags=["Workforce"])
Rate = Annotated[int, Field(strict=True, gt=0, le=10**9)]
Minutes = Annotated[int, Field(strict=True, ge=0, le=1440)]
Revision = Annotated[int, Field(strict=True, ge=0, le=2147483646)]


class RegisterEmployee(Command):
    action: Literal["register"]
    farm: UUID
    number: Name
    name: Name
    job: Name
    day: date
    end: date | None = None
    kind: Literal["casual", "permanent"]
    basis: Literal["hourly", "monthly"]
    rate: Rate
    overtime_rate: Rate

    @model_validator(mode="after")
    def valid_dates(self):
        if self.end and self.end < self.day:
            raise ValueError("Invalid contract dates")
        return self


class StaffCommand(Command):
    employee: UUID


class Attendance(StaffCommand):
    action: Literal["attendance"]
    day: date
    regular: Minutes
    overtime: Minutes
    revision: Revision

    @model_validator(mode="after")
    def valid_day(self):
        if self.regular + self.overtime > 1440:
            raise ValueError("Invalid duration")
        return self


class AssignTask(StaffCommand):
    action: Literal["assign"]
    day: date
    title: Name


class CompleteTask(StaffCommand):
    action: Literal["complete"]
    task: UUID


class IssueSlip(StaffCommand):
    action: Literal["issue"]
    day: date
    revision: Revision
    gross: int = Field(strict=True, gt=0, le=10**12)
    confirmed: StrictBool


class PaidSlip(StaffCommand):
    action: Literal["paid"]
    day: date
    slip: UUID
    confirmed: StrictBool


@router.get("")
def current(db: DB):
    return db.scalar(text("SELECT ifarm.workforce_book(NULL)"))


@router.get("/{month}")
def book(month: date, db: DB):
    return db.scalar(text("SELECT ifarm.workforce_book(:month)"), {"month": month})


@router.post("")
def save(
    body: Annotated[
        RegisterEmployee
        | Attendance
        | AssignTask
        | CompleteTask
        | IssueSlip
        | PaidSlip,
        Body(discriminator="action"),
    ],
    db: DB,
):
    data = body.model_dump_json()
    return {
        "id": db.scalar(
            text("SELECT ifarm.workforce_save(:req,:fingerprint,CAST(:b AS jsonb))"),
            {
                "req": body.request_id,
                "fingerprint": sha256(data.encode()).hexdigest(),
                "b": data,
            },
        )
    }
