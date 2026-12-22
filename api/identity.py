"""Local pilot accounts. Email identifies the account, not verified mailbox ownership."""

from hashlib import sha256
from secrets import token_urlsafe
from typing import Annotated, Literal
from uuid import UUID

from argon2 import PasswordHasher
from argon2.exceptions import VerifyMismatchError
from fastapi import APIRouter, Depends, HTTPException, Request
from fastapi.security import HTTPAuthorizationCredentials
from pydantic import (
    BaseModel,
    ConfigDict,
    EmailStr,
    Field,
    SecretStr,
    StringConstraints,
)
from sqlalchemy import text, create_engine
from os import environ

from api.access import DB, bearer, engine

router = APIRouter(prefix="/v1", tags=["Accounts"])
limiter = create_engine(
    environ["DATABASE_URL"], pool_size=2, max_overflow=2, hide_parameters=True
)
hasher = PasswordHasher()
dummy = hasher.hash(token_urlsafe(32))
Name = Annotated[
    str, StringConstraints(strip_whitespace=True, min_length=1, max_length=100)
]
Password = Annotated[SecretStr, Field(min_length=15, max_length=128)]
Auth = Annotated[HTTPAuthorizationCredentials, Depends(bearer)]


class Body(BaseModel):
    model_config = ConfigDict(extra="forbid")


class Credentials(Body):
    email: EmailStr
    password: Password


class Registration(Credentials):
    name: Name
    workspace: Name
    kind: Literal["farmer", "buyer"]


class Recovery(Credentials):
    recovery_code: SecretStr = Field(min_length=32, max_length=100)


class PasswordChange(Body):
    current: Password
    password: Password


class Edit(Body):
    name: Name
    locale: Literal["en", "st"]


class Switch(Body):
    workspace: UUID


class Invitation(Body):
    recipient: UUID
    role: Literal["worker", "manager"]
    site: UUID | None = None


class Redemption(Body):
    code: SecretStr = Field(min_length=32, max_length=100)


def digest(value):
    return sha256(value.encode()).digest()


def throttle(request: Request, operation: str, login: str):
    # Independent transaction retains counts even after a failed authentication.
    ip = request.client.host if request.client else "unknown"
    with limiter.begin() as c:
        for group, limit in [(f"ip:{ip}", 120), (f"{operation}:{login}", 10)]:
            if not c.scalar(
                text("SELECT ifarm.count_attempt(:k,CAST(:m AS integer))"),
                dict(k=digest(group), m=limit),
            ):
                raise HTTPException(
                    429, "Too many attempts. Wait ten minutes before retrying."
                )


def check(encoded, secret):
    try:
        hasher.verify(encoded or dummy, secret.get_secret_value())
    except VerifyMismatchError:
        raise HTTPException(401, "Incorrect email or password.") from None
    if not encoded:
        raise HTTPException(401, "Incorrect email or password.")


@router.post("/auth/register", status_code=201)
def register(request: Request, body: Registration):
    mail = body.email.lower()
    throttle(request, "register", mail)
    recovery = token_urlsafe(32)
    token = token_urlsafe(32)
    ph = hasher.hash(body.password.get_secret_value())
    with engine.begin() as c:
        c.execute(
            text("SELECT ifarm.enroll(:email,:name,:kind,:workspace,:ph,:rec,:token)"),
            dict(
                email=mail,
                name=body.name,
                kind=body.kind,
                workspace=body.workspace,
                ph=ph,
                rec=digest(recovery),
                token=digest(token),
            ),
        )
    return {"token": token, "recovery_code": recovery}


@router.post("/auth/login")
def login(request: Request, body: Credentials):
    mail = body.email.lower()
    throttle(request, "login", mail)
    with engine.begin() as c:
        ph = c.scalar(text("SELECT ifarm.login_hash(:mail)"), {"mail": mail})
    check(ph, body.password)
    token = token_urlsafe(32)
    with engine.begin() as c:
        c.execute(
            text("SELECT ifarm.issue_pass(:mail,:expected,:token)"),
            dict(mail=mail, expected=ph, token=digest(token)),
        )
    return {"token": token}


@router.post("/auth/recover")
def recover(request: Request, body: Recovery):
    mail = body.email.lower()
    throttle(request, "recover", mail)
    replacement = token_urlsafe(32)
    new_hash = hasher.hash(body.password.get_secret_value())
    with engine.begin() as c:
        ok = c.scalar(
            text("SELECT ifarm.reset_secret(:mail,:proof,:new,:rec)"),
            dict(
                mail=mail,
                proof=digest(body.recovery_code.get_secret_value()),
                new=new_hash,
                rec=digest(replacement),
            ),
        )
        if not ok:
            raise HTTPException(401, "Invalid account or recovery code.")
    return {"recovery_code": replacement}


@router.post("/auth/password")
def change_password(request: Request, body: PasswordChange, db: DB):
    profile = db.scalar(text("SELECT ifarm.my_profile()"))
    if not profile:
        raise HTTPException(403, "A registered account is required.")
    throttle(request, "change", profile["email"])
    ph = db.scalar(text("SELECT ifarm.login_hash(:mail)"), {"mail": profile["email"]})
    check(ph, body.current)
    if body.password == body.current:
        raise HTTPException(422, "Choose a different password.")
    code = token_urlsafe(32)
    db.execute(
        text("SELECT ifarm.change_secret(:expected,:ph,:code)"),
        dict(
            expected=ph,
            ph=hasher.hash(body.password.get_secret_value()),
            code=digest(code),
        ),
    )
    return {"recovery_code": code}


@router.post("/auth/logout")
def logout(db: DB, auth: Auth, everywhere: bool = False):
    db.execute(
        text("SELECT ifarm.sign_out(:d,:all_sessions)"),
        dict(d=digest(auth.credentials), all_sessions=everywhere),
    )
    return {"signed_out": True}


@router.post("/account/profile")
def edit(body: Edit, db: DB):
    db.execute(text("SELECT ifarm.edit_profile(:name,:locale)"), body.model_dump())
    return {"updated": True}


@router.post("/account/switch")
def switch(body: Switch, db: DB, auth: Auth):
    db.execute(
        text("SELECT ifarm.switch_workspace(:d,:workspace)"),
        dict(d=digest(auth.credentials), workspace=body.workspace),
    )
    return {"switched": True}


@router.post("/team/invite", status_code=201)
def invite(body: Invitation, db: DB):
    if (body.role == "worker") != (body.site is not None):
        raise HTTPException(422, "Select one site for workers only.")
    code = token_urlsafe(32)
    invite_id = db.scalar(
        text("SELECT ifarm.invite_staff(:recipient,:role,:site,:code)"),
        dict(**body.model_dump(), code=digest(code)),
    )
    return {"id": invite_id, "code": code}


@router.post("/team/accept")
def accept(body: Redemption, db: DB):
    workspace = db.scalar(
        text("SELECT ifarm.accept_staff(:code)"),
        dict(code=digest(body.code.get_secret_value())),
    )
    return {"workspace": workspace}


@router.post("/team/{kind}/{item}/remove")
def remove(kind: Literal["member", "invite"], item: UUID, db: DB):
    db.execute(
        text("SELECT ifarm.remove_staff(:id,:pending)"),
        dict(id=item, pending=kind == "invite"),
    )
    return {"removed": True}
