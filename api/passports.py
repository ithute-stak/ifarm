"""Individual livestock passports and simulated sales. No payment or official registry link."""

import base64
import hashlib
import io
from datetime import date
from decimal import Decimal
from typing import Annotated, Literal
from uuid import UUID

import qrcode
from fastapi import APIRouter, Body, HTTPException
from PIL import Image, ImageOps
from pydantic import BaseModel, ConfigDict, Field, AwareDatetime, model_validator
from sqlalchemy import text
from api.access import DB

router = APIRouter(prefix="/v1/livestock", tags=["Livestock"])
Label = Annotated[str, Field(min_length=1, max_length=100)]
Amount = Annotated[int, Field(gt=0, le=10**11)]


class Command(BaseModel):
    model_config = ConfigDict(
        extra="forbid", str_strip_whitespace=True, allow_inf_nan=False
    )
    request_id: UUID


class Tag(Command):
    tag_kind: Literal["ear", "rfid"]
    issuer: Label
    tag: Label


class Register(Tag):
    action: Literal["register"]
    species: Literal["cattle", "sheep", "goat", "horse", "donkey", "pig", "chicken"]
    breed: Label
    sex: Literal["female", "male"]
    day: date
    estimated: bool = False
    markings: Label
    evidence: Label
    dam: UUID | None = None
    sire: UUID | None = None


class ExtraTag(Tag):
    action: Literal["tag"]
    animal: UUID


class Existing(Command):
    animal: UUID


class Weight(Existing):
    action: Literal["weight"]
    day: date
    weight: Decimal = Field(gt=0, max_digits=10, decimal_places=3)


class Breeding(Existing):
    action: Literal["breeding"]
    day: date
    notes: Label


class Flag(Existing):
    action: Literal["flag"]
    reason: Literal["lost", "stolen", "ownership dispute"]


class Photo(Existing):
    action: Literal["photo"]
    image: str = Field(max_length=2796204)


class Listing(Existing):
    action: Literal["list"]
    amount: Amount
    closes: AwareDatetime | None = None
    step: Amount | None = None

    @model_validator(mode="after")
    def check_pair(self):
        if (self.closes is None) != (self.step is None):
            raise ValueError("Specify both closing time and minimum increment")
        return self


class Offer(Existing):
    action: Literal["bid", "buy"]
    listing: UUID
    amount: Amount


class Finish(Existing):
    action: Literal["withdraw", "close"]
    listing: UUID


class Deal(Existing):
    action: Literal["confirm", "cancel"]
    deal: UUID


def thumbnail(raw: str):
    try:
        data = base64.b64decode(raw, validate=True)
        with Image.open(io.BytesIO(data), formats=["JPEG", "PNG"]) as image:
            if len(data) > 2097152 or image.width * image.height > 12000000:
                raise ValueError()
            image.thumbnail((640, 640))
            clean = ImageOps.exif_transpose(image).convert("RGB")
            buf = io.BytesIO()
            clean.save(buf, "JPEG", quality=80)
            return base64.b64encode(buf.getvalue()).decode()
    except (ValueError, OSError, Image.DecompressionBombError, SyntaxError):
        raise HTTPException(
            422, "Choose a JPEG or PNG up to 2 MiB and 12 megapixels."
        ) from None


@router.get("")
def book(db: DB):
    return db.scalar(text("SELECT ifarm.passport_book()"))


@router.get("/{animal}")
def detail(animal: UUID, db: DB):
    result = db.scalar(text("SELECT ifarm.passport_detail(:id)"), {"id": animal})
    buf = io.BytesIO()
    qrcode.make(result["number"]).save(buf, format="PNG")
    result["qr"] = base64.b64encode(buf.getvalue()).decode()
    return result


@router.post("")
def save(
    body: Annotated[
        Register
        | ExtraTag
        | Weight
        | Breeding
        | Flag
        | Photo
        | Listing
        | Offer
        | Finish
        | Deal,
        Body(discriminator="action"),
    ],
    db: DB,
):
    import json

    payload = body.model_dump(mode="json", exclude={"request_id"})
    fingerprint = hashlib.sha256(
        json.dumps(payload, sort_keys=True).encode()
    ).hexdigest()
    if isinstance(body, Photo):
        payload["jpeg"] = thumbnail(payload.pop("image"))
    return db.scalar(
        text("SELECT ifarm.passport_action(:req,:hash,CAST(:body AS jsonb))"),
        dict(req=body.request_id, hash=fingerprint, body=json.dumps(payload)),
    )
