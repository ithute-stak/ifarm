"""Monthly farm cashbook, product costs and budgets in lisente."""

from datetime import date
from typing import Annotated, Literal
from uuid import UUID

from fastapi import APIRouter, Body, HTTPException
from pydantic import Field, field_validator
from sqlalchemy import text

from api.access import DB
from api.health import Command

router = APIRouter(prefix="/v1/accounting", tags=["Farm accounting"])
Money = Annotated[int, Field(strict=True, ge=0, le=10**10)]


class FarmEntry(Command):
    action: Literal["entry"]
    farm: UUID
    day: date
    direction: Literal["income", "expense"]
    category: str = Field(min_length=1, max_length=90)
    amount: int = Field(strict=True, gt=0, le=10**10)
    product: str | None = Field(None, min_length=1, max_length=40)


class MonthlyPlan(Command):
    action: Literal["plan"]
    farm: UUID
    day: date
    revision: int = Field(strict=True, ge=0, le=2147483646)
    opening: int = Field(strict=True, ge=-(10**10), le=10**10)
    expected: Money
    budget: Money

    @field_validator("day")
    @classmethod
    def first(cls, value: date):
        if value.day != 1:
            raise ValueError("Use the first day of the month")
        return value


@router.get("")
def current_book(db: DB):
    return db.scalar(text("SELECT ifarm.accounting_book(NULL)"))


@router.get("/{month}")
def book(db: DB, month: date):
    if month.day != 1:
        raise HTTPException(422, "Choose the first day of the month.")
    return db.scalar(text("SELECT ifarm.accounting_book(:month)"), {"month": month})


@router.post("")
def save(
    body: Annotated[FarmEntry | MonthlyPlan, Body(discriminator="action")], db: DB
):
    return {
        "id": db.scalar(
            text("SELECT ifarm.accounting_save(CAST(:b AS jsonb))"),
            {"b": body.model_dump_json()},
        )
    }
