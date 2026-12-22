"""Pilot vehicle dispatch and farm equipment scheduling."""

import base64
from io import BytesIO
from PIL import Image, ImageOps
from hashlib import sha256
from typing import Annotated, Literal
from uuid import UUID

from fastapi import APIRouter, Body, HTTPException
from pydantic import BaseModel, AwareDatetime, Field, model_validator
from sqlalchemy import text

from api.access import DB
from api.reviews import scores
from api.health import Command, Name

router = APIRouter(prefix="/v1/logistics", tags=["Logistics"])
Rate = Annotated[int, Field(gt=0, le=10**9, strict=True)]


class Listing(Command):
    action: Literal["list"]
    site: UUID
    kind: Literal["vehicle", "equipment"]
    name: Name
    price: Rate
    capacity: int | None = Field(default=None, ge=1, le=1000000, strict=True)

    @model_validator(mode="after")
    def pack_limit(self):
        if (self.kind == "vehicle") != (self.capacity is not None):
            raise ValueError("Vehicle pack limit required")
        return self


class Unlist(Command):
    action: Literal["unlist"]
    resource: UUID


class Booking(Command):
    action: Literal["book"]
    resource: UUID
    price: Rate
    start: AwareDatetime
    end: AwareDatetime
    sale: UUID | None = None
    district: Name | None = None


class Transition(Command):
    action: Literal["accept", "cancel", "start", "return", "finish"]
    booking: UUID


class FreightInvite(Command):
    action: Literal["invite"]
    vehicles: list[UUID] = Field(min_length=1, max_length=20)
    sale: UUID
    additional_sales: list[UUID] = Field(default_factory=list, max_length=19)
    district: Name
    start: AwareDatetime
    end: AwareDatetime


class FreightPrice(Command):
    action: Literal["bid", "award"]
    bid: UUID
    amount: Rate


class FreightWithdraw(Command):
    action: Literal["withdraw_bid"]
    bid: UUID


class FreightClose(Command):
    action: Literal["close_call"]
    call: UUID


class DemoHold(Command):
    action: Literal["demo_hold"]
    booking: UUID
    expected: int = Field(gt=0, le=9007199254740990, strict=True)


class ReportIssue(Command):
    action: Literal["report_issue"]
    escrow: UUID
    reason: Literal["damage", "missing", "wrong_product", "failed_delivery"]
    details: str = Field(min_length=5, max_length=1000)
    photo: str | None = Field(default=None, max_length=1400000)


class RefundLine(BaseModel):
    model_config = {"extra": "forbid"}
    id: UUID
    refund: int = Field(ge=0, le=9007199254740990, strict=True)


class ResolveIssue(Command):
    action: Literal["resolve_issue"]
    escrow: UUID
    reason: Literal["automatic", "damage", "missing", "wrong_product", "failed_delivery"]
    booking_state: Literal["completed", "cancelled", "active"]
    decision: str = Field(min_length=5, max_length=1000)
    lines: list[RefundLine] = Field(min_length=2, max_length=21)


def clean_photo(encoded: str) -> str:
    try:
        raw = base64.b64decode(encoded, validate=True)
        if len(raw) > 1048576:
            raise ValueError
        with Image.open(BytesIO(raw), formats=["JPEG", "PNG"]) as img:
            if img.width * img.height > 6000000 or getattr(img, "is_animated", False):
                raise ValueError
            img.thumbnail((1600, 1600))
            pixels = ImageOps.exif_transpose(img).convert("RGB")
            pixels.info.clear()
            output = BytesIO()
            pixels.save(output, "JPEG", quality=80)
            if output.tell() > 1048576:
                raise ValueError
            return base64.b64encode(output.getvalue()).decode("ascii")
    except (ValueError, OSError, SyntaxError, Image.DecompressionBombError, OverflowError):
        raise HTTPException(422, "Use a still JPEG or PNG of up to 1 MiB and 6 megapixels.") from None


@router.get("/evidence/{escrow}")
def evidence(escrow: UUID, db: DB):
    image = db.scalar(text("SELECT ifarm.dispute_photo(:id)"), {"id": escrow})
    return {"photo": base64.b64encode(image).decode("ascii")}


@router.get("")
def book(db: DB):
    data, calls, manifests, demo, issues = db.execute(text(
        "SELECT ifarm.logistics_book(), ifarm.freight_board(), ifarm.manifests(), ifarm.demo_book(), ifarm.dispute_board()"
    )).one()
    vehicles = [r for r in data["resources"] if r["kind"] == "vehicle"]
    bids = [b for c in calls if c["sale"] for b in c["bids"]]
    for kind, entries in (("vehicle", vehicles), ("bid", bids)):
        ratings = scores(db, kind, (item["id"] for item in entries))
        for item in entries:
            item["rating"] = ratings.get(item["id"])
    data["calls"] = calls
    demo["issues"] = issues
    data["demo"] = demo
    reserved = set()
    for entry in calls + data["bookings"]:
        stops = manifests.get(entry["id"])
        if not stops:
            continue
        entry["stops"] = stops
        entry["packs"] = sum(stop["packs"] for stop in stops)
        if "state" in entry:
            entry["collected"] = all(stop["state"] == "collected" for stop in stops)
            if entry["state"] != "cancelled":
                reserved.update(stop["sale"] for stop in stops)
    data["sales"] = [s for s in data["sales"] if s["id"] not in reserved]
    return data


@router.post("")
def save(
    body: Annotated[
        Listing | Unlist | Booking | Transition | FreightInvite | FreightPrice | FreightWithdraw | FreightClose | DemoHold | ReportIssue | ResolveIssue,
        Body(discriminator="action")
    ],
    db: DB,
):
    # Preserve the original single-order replay fingerprint.
    omit = {"additional_sales"} if isinstance(body, FreightInvite) and not body.additional_sales else set()
    data = body.model_dump_json(exclude=omit)
    fingerprint = sha256(data.encode()).hexdigest()
    statement = (
        "SELECT ifarm.freight_save(:req,:hash,CAST(:body AS jsonb))"
        if isinstance(body, (FreightInvite, FreightPrice, FreightWithdraw, FreightClose))
        else "SELECT ifarm.logistics_action(:req,:hash,CAST(:body AS jsonb))"
    )
    if isinstance(body, DemoHold):
        statement = "SELECT ifarm.demo_hold(:req,:hash,CAST(:body AS jsonb))"
    if isinstance(body, (ReportIssue, ResolveIssue)):
        statement = "SELECT ifarm.dispute_action(:req,:hash,CAST(:body AS jsonb))"
        if isinstance(body, ReportIssue) and body.photo is not None:
            data = body.model_copy(update={"photo": clean_photo(body.photo)}).model_dump_json()
    return {
        "id": db.scalar(
            text(statement),
            {
                "req": body.request_id,
                "hash": fingerprint,
                "body": data,
            },
        )
    }
