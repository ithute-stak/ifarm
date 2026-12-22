"""Transaction-backed buyer feedback. No public comments or author details."""

from typing import Annotated, Literal
from uuid import UUID

from fastapi import APIRouter
from pydantic import Field, model_validator
from sqlalchemy import text

from api.access import DB
from api.health import Command

router = APIRouter(prefix="/v1/reviews", tags=["Reviews"])
Stars = Annotated[int, Field(strict=True, ge=1, le=5)]


class TradeReview(Command):
    kind: Literal["farm", "carrier"]
    target: UUID
    stars: Stars
    quality: Stars | None = None
    note: str | None = Field(default=None, min_length=1, max_length=400)

    @model_validator(mode="after")
    def require_product_rating(self):
        if (self.kind == "farm") != (self.quality is not None):
            raise ValueError("Quality is required for farm orders only")
        return self


@router.get("")
def reviews(db: DB):
    return db.scalar(text("SELECT ifarm.review_book()"))


@router.post("")
def review(body: TradeReview, db: DB):
    return {"id": db.scalar(text("SELECT ifarm.review_save(CAST(:data AS jsonb))"),
                            {"data": body.model_dump_json()})}


def scores(db, kind, keys):
    ids = list({UUID(str(key)) for key in keys})
    if not ids:
        return {}
    return db.scalar(text("SELECT ifarm.review_scores(:kind,CAST(:ids AS uuid[]))"),
                     {"kind": kind, "ids": ids})
