"""Private production trends and opt-in district observations."""

from fastapi import APIRouter
from pydantic import BaseModel, ConfigDict, Field
from sqlalchemy import text

from api.access import DB

router = APIRouter(prefix="/v1/insights", tags=["Research Information Tank"])


class Choice(BaseModel):
    model_config = ConfigDict(extra="forbid", strict=True)
    opt_in: bool
    revision: int = Field(ge=0, le=2147483646)


@router.get("")
def dashboard(db: DB):
    return db.scalar(text("SELECT ifarm.rit_dashboard()"))


@router.post("/consent")
def consent(body: Choice, db: DB):
    revision = db.scalar(
        text("SELECT ifarm.rit_choice(:opt_in,:revision)"), body.model_dump()
    )
    return {"revision": revision}
