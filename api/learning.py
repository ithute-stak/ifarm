"""Farmer guides and private extension questions."""

from hashlib import sha256
from typing import Annotated, Literal
from uuid import UUID

from fastapi import APIRouter, Body
from pydantic import Field, StrictBool
from sqlalchemy import text

from api.access import DB
from api.health import Command, Notes

router = APIRouter(prefix="/v1/learning", tags=["Learning"])


class Bookmark(Command):
    action: Literal["bookmark"]
    lesson: str = Field(max_length=40)
    saved: StrictBool


class Quiz(Command):
    action: Literal["quiz"]
    lesson: str = Field(max_length=40)
    choice: int = Field(strict=True, ge=0, le=2)


class Ask(Command):
    action: Literal["ask"]
    lesson: str = Field(max_length=40)
    language: Literal["en", "st"]
    adviser: UUID
    message: Notes
    consent: StrictBool


class Answer(Command):
    action: Literal["answer"]
    ticket: UUID
    message: Notes


class WithdrawQuestion(Command):
    action: Literal["withdraw"]
    ticket: UUID


@router.get("")
def book(db: DB):
    return db.scalar(text("SELECT ifarm.learning_book()"))


@router.post("")
def save(
    body: Annotated[
        Bookmark | Quiz | Ask | Answer | WithdrawQuestion, Body(discriminator="action")
    ],
    db: DB,
):
    data = body.model_dump_json()
    return {
        "result": db.scalar(
            text("SELECT ifarm.learning_action(:req,:hash,CAST(:body AS jsonb))"),
            {
                "req": body.request_id,
                "hash": sha256(data.encode()).hexdigest(),
                "body": data,
            },
        )
    }
