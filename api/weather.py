"""Site forecasts. Only an explicit owner refresh contacts the optional provider."""

import json
import os
from datetime import date, datetime, timedelta
from typing import Annotated, Literal
from uuid import UUID
from zoneinfo import ZoneInfo

import httpx
from fastapi import APIRouter, Body, HTTPException
from pydantic import BaseModel, ConfigDict, Field, StrictBool, model_validator
from sqlalchemy import text

from api.access import DB

router = APIRouter(prefix="/v1/weather", tags=["Farm weather"])
ZONE = "Africa/Maseru"
METRICS = {
    "temperature_2m_min": ("low", "°C"),
    "temperature_2m_max": ("high", "°C"),
    "precipitation_sum": ("precipitation", "mm"),
    "wind_speed_10m_max": ("wind", "km/h"),
}
Temp = Annotated[float, Field(ge=-90, le=65, strict=True)]


class Input(BaseModel):
    model_config = ConfigDict(extra="forbid", allow_inf_nan=False)


class Day(Input):
    day: date
    low: Temp
    high: Temp
    precipitation: float = Field(ge=0, le=3000, strict=True)
    wind: float = Field(ge=0, le=600, strict=True)

    @model_validator(mode="after")
    def range_check(self):
        if self.low > self.high:
            raise ValueError("Invalid range")
        return self


class Command(Input):
    site: UUID
    revision: int = Field(ge=0, lt=2**31 - 1, strict=True)


class Manual(Command):
    action: Literal["manual"]
    forecast: Day


class Limits(Command):
    action: Literal["limits"]
    cold: Temp
    heat: Temp
    wet: float = Field(gt=0, le=3000, strict=True)
    wind: float = Field(gt=0, le=600, strict=True)

    @model_validator(mode="after")
    def range_check(self):
        if self.cold >= self.heat:
            raise ValueError("Invalid limits")
        return self


class Refresh(Command):
    action: Literal["refresh"]
    consent: StrictBool


class Seen(Command):
    action: Literal["seen"]
    forecast: UUID


def enabled():
    return os.getenv("IFARM_OPEN_METEO") == "1"


def fetch_week(point):
    today = datetime.now(ZoneInfo(ZONE)).date()
    try:
        response = httpx.get(
            "https://api.open-meteo.com/v1/forecast",
            params={
                **point,
                "daily": ",".join(METRICS),
                "timezone": ZONE,
                "forecast_days": 7,
                "wind_speed_unit": "kmh",
                "precipitation_unit": "mm",
                "temperature_unit": "celsius",
            },
            timeout=6,
            follow_redirects=False,
        )
        response.raise_for_status()
        raw = response.json()
        days = raw["daily"]
        if days["time"] != [(today + timedelta(days=i)).isoformat() for i in range(7)]:
            raise ValueError("Unexpected dates")
        for key, (_, unit) in METRICS.items():
            if (
                raw["daily_units"][key] != unit
                or not isinstance(days[key], list)
                or len(days[key]) != 7
            ):
                raise ValueError("Unexpected units or missing data")
        return [
            Day(
                day=day, **{field: days[key][i] for key, (field, _) in METRICS.items()}
            ).model_dump(mode="json")
            for i, day in enumerate(days["time"])
        ]
    except (httpx.HTTPError, ValueError, KeyError, TypeError, IndexError):
        raise HTTPException(
            502,
            "Weather provider unavailable or incomplete. Previous forecasts retained.",
        ) from None


@router.get("")
def book(db: DB):
    data = db.scalar(text("SELECT ifarm.weather_book()"))
    data["online"] = enabled() and data["owner"]
    return data


@router.post("")
def save(
    body: Annotated[Manual | Limits | Refresh | Seen, Body(discriminator="action")],
    db: DB,
):
    params = {"k": body.site, "rev": body.revision}
    if isinstance(body, Refresh):
        if not enabled() or not body.consent:
            raise HTTPException(
                403, "Provider refresh requires pilot activation and consent."
            )
        point = db.scalar(text("SELECT ifarm.weather_point(:k,:rev)"), params)
        values = {"days": fetch_week(point)}
    elif isinstance(body, Manual):
        values = {"days": [body.forecast.model_dump(mode="json")]}
    else:
        values = body.model_dump(mode="json")
    return {
        "revision": db.scalar(
            text("SELECT ifarm.weather_save(:k,:rev,:op,CAST(:data AS jsonb))"),
            {**params, "op": body.action, "data": json.dumps(values)},
        )
    }
