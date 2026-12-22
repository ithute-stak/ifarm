"""A personal, workspace-scoped inbox. No outbound delivery."""
from typing import Annotated

from fastapi import APIRouter
from pydantic import BaseModel, ConfigDict, Field
from sqlalchemy import text

from api.access import DB

router = APIRouter(prefix="/v1/notifications", tags=["Notifications"])


class ReadItems(BaseModel):
    model_config = ConfigDict(extra="forbid")
    items: list[Annotated[str, Field(min_length=1, max_length=180)]] = Field(
        min_length=1, max_length=100
    )


@router.get("")
def notifications(db: DB):
    return db.scalar(text("SELECT ifarm.inbox(NULL)"))


@router.post("/read")
def acknowledge(body: ReadItems, db: DB):
    return db.scalar(text("SELECT ifarm.inbox(CAST(:items AS text[]))"), {"items": body.items})
