import base64
import binascii
import hashlib
import json
import os
from datetime import date
from decimal import Decimal
from pathlib import Path
from typing import Annotated, Literal
from uuid import UUID, uuid4

from fastapi import APIRouter, HTTPException
from pydantic import BaseModel, ConfigDict, Field, model_validator
from sqlalchemy import text
from api.access import DB

router = APIRouter(prefix="/v1/land", tags=["Land"])
Name = Annotated[str, Field(min_length=1, max_length=100)]
Positive = Annotated[Decimal, Field(gt=0, decimal_places=4, max_digits=18)]
Point = tuple[
    Annotated[float, Field(ge=-180, le=180)], Annotated[float, Field(ge=-90, le=90)]
]


class Input(BaseModel):
    model_config = ConfigDict(
        extra="forbid", str_strip_whitespace=True, allow_inf_nan=False
    )


class Boundary(Input):
    site: UUID
    name: Name
    points: list[Point] = Field(min_length=3, max_length=500)
    field: UUID | None = None
    revision: int | None = Field(default=None, ge=1, le=2**63 - 1)

    @model_validator(mode="after")
    def validate_ring(self):
        if (self.field is None) != (self.revision is None) or len(set(self.points)) < 3:
            raise ValueError("Bad revision or ring")
        return self


class Activity(Input):
    kind: Literal["soil", "irrigation", "planting", "harvest", "inspection", "other"]
    day: date
    notes: str = Field(min_length=1, max_length=500)
    ph: Decimal | None = Field(default=None, ge=0, le=14)
    litres: Positive | None = None


class Crop(Input):
    product: Literal["MAIZE", "CABBAGE"]
    variety: Name
    planted: date
    amount: Positive
    start: date
    end: date


class Evidence(Input):
    caption: Name
    pdf: str = Field(max_length=1398104)


def folder():
    path = Path(os.environ.get("IFARM_FILES", "private/land"))
    path.mkdir(mode=0o700, parents=True, exist_ok=True)
    return path


@router.get("")
def land(db: DB):
    return db.scalar(text("SELECT ifarm.land_overview()"))


@router.post("/fields")
def boundary(body: Boundary, db: DB):
    ring = body.points.copy()
    if ring[0] != ring[-1]:
        ring.append(ring[0])
    shape = json.dumps(dict(type="Polygon", coordinates=[ring]))
    return db.scalar(
        text(
            "SELECT ifarm.map_field(:site,:field,CAST(:revision AS bigint),:name,CAST(:shape AS jsonb))"
        ),
        dict(**body.model_dump(exclude={"points"}), shape=shape),
    )


@router.get("/fields/{field}")
def history(field: UUID, db: DB):
    return db.scalar(text("SELECT ifarm.land_history(:id)"), {"id": field})


@router.post("/fields/{field}/activities", status_code=201)
def record(field: UUID, body: Activity, db: DB):
    return {
        "id": db.scalar(
            text("SELECT ifarm.record_land(:id,:day,:kind,:notes,:ph,:litres)"),
            dict(id=field, **body.model_dump()),
        )
    }


@router.post("/fields/{field}/forecasts", status_code=201)
def forecast(field: UUID, body: Crop, db: DB):
    return {
        "id": db.scalar(
            text(
                "SELECT ifarm.forecast_field(:id,:product,:variety,:planted,:amount,:start,:end)"
            ),
            dict(id=field, **body.model_dump()),
        )
    }


@router.post("/fields/{field}/files", status_code=201)
def upload(field: UUID, body: Evidence, db: DB):
    try:
        raw = base64.b64decode(body.pdf, validate=True)
    except (ValueError, binascii.Error):
        raise HTTPException(422, "Invalid base64") from None
    if (
        len(raw) > 1048576
        or not raw.startswith(b"%PDF-")
        or not raw.rstrip().endswith(b"%%EOF")
    ):
        raise HTTPException(422, "Choose a PDF up to 1 MiB.")
    key = uuid4()
    doc = db.scalar(
        text("SELECT ifarm.attach_land(:id,:caption,:storage,:digest)"),
        dict(
            id=field,
            caption=body.caption,
            storage=key,
            digest=hashlib.sha256(raw).hexdigest(),
        ),
    )
    path = folder() / str(key)
    with path.open("xb") as file:
        file.write(raw)
    return {"id": doc}


@router.get("/fields/{field}/files/{file_id}")
def download(field: UUID, file_id: UUID, db: DB):
    file = db.execute(
        text("SELECT * FROM ifarm.find_land_file(:id,:file)"),
        dict(id=field, file=file_id),
    ).first()
    if not file:
        raise HTTPException(404, "Document unavailable")
    try:
        raw = (folder() / str(file.storage)).read_bytes()
    except FileNotFoundError:
        raise HTTPException(404, "Document unavailable") from None
    if hashlib.sha256(raw).hexdigest() != file.checksum:
        raise HTTPException(409, "File integrity check failed")
    return {"pdf": base64.b64encode(raw).decode("ascii")}
