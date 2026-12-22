"""Reviewed district summaries and independent weekly market survey."""

from datetime import date
from decimal import Decimal
from typing import Annotated, Literal
from uuid import UUID

from fastapi import APIRouter, Body
from pydantic import BaseModel, ConfigDict, Field, StrictBool
from sqlalchemy import text

from api.access import DB

router = APIRouter(prefix="/v1/districts", tags=["Districts"])


class MarketReport(BaseModel):
    model_config = ConfigDict(extra="forbid")
    action: Literal["report"]
    code: str = Field(min_length=1, max_length=40)
    district: str = Field(min_length=1, max_length=80)
    week: date
    amount: Decimal = Field(gt=0, le=100000000, decimal_places=4)
    price_minor: int | None = Field(default=None, strict=True, ge=1, le=100000000)
    consent: StrictBool


class WithdrawReport(BaseModel):
    model_config = ConfigDict(extra="forbid")
    action: Literal["withdraw"]
    report: UUID


@router.get("")
def districts(db: DB):
    return db.scalar(text("SELECT ifarm.district_book()"))


@router.post("")
def save(
    body: Annotated[MarketReport | WithdrawReport, Body(discriminator="action")], db: DB
):
    return {
        "id": db.scalar(
            text("SELECT ifarm.district_save(CAST(:b AS jsonb))"),
            {"b": body.model_dump_json()},
        )
    }
