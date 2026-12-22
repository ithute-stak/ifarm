"""Comparisons over reviewed district releases, never individual submissions."""

from datetime import date, timedelta
from decimal import Decimal, ROUND_HALF_UP

from fastapi import APIRouter
from sqlalchemy import text

from api.access import DB

router = APIRouter(prefix="/v1/market-intelligence", tags=["Market intelligence"])


def mean(values):
    if not values:
        return None
    return float((sum(values) / len(values)).quantize(Decimal("0.0001"), rounding=ROUND_HALF_UP))


def total(rows, key):
    return float(sum(Decimal(str(r[key])) for r in rows)) if rows else None


def outlook(book):
    latest = date.fromisoformat(book["latest"])
    weeks = [(latest - timedelta(weeks=i)).isoformat() for i in range(3, -1, -1)]
    areas = set(book["districts"])
    market = {(r["code"], r["week"], r["district"]): r for r in book["market"]
              if r["district"] in areas}
    production = {(r["code"], r["week"], r["district"]): r for r in book["production"]
                  if r["district"] in areas} if book["productionAllowed"] else {}
    products = []
    for product in book["products"]:
        code = product["code"]
        series = []
        previous = {}
        for week in weeks:
            districts = []
            prices = {}
            for district in book["districts"]:
                key = (code, week, district)
                m, output = market.get(key), production.get(key)
                if not m and not output:
                    continue
                row = {"district": district}
                if m:
                    prices[district] = Decimal(str(m["price"]))
                    row.update({k: m[k] for k in ("price", "offered", "wanted", "sellers", "buyers")})
                    row["balance"] = float(Decimal(str(m["wanted"])) - Decimal(str(m["offered"])))
                    row["change"] = float(prices[district] - previous[district]) if district in previous else None
                if output:
                    row["usable"] = output["usable"]
                districts.append(row)
            samples = [r for r in districts if "price" in r]
            output_samples = [r for r in districts if "usable" in r]
            shared = prices.keys() & previous.keys()
            summary = {
                "week": week, "coverage": len(prices), "price": mean(list(prices.values())),
                "offered": total(samples, "offered"), "wanted": total(samples, "wanted"),
                "matched": len(shared),
                "change": mean([prices[d] - previous[d] for d in shared]),
                "districts": districts,
            }
            if book["productionAllowed"]:
                summary.update(usable=total(output_samples, "usable"), production_coverage=len(output_samples))
            series.append(summary)
            previous = prices
        products.append({**product, "weeks": series})
    return {"districts": book["districts"], "products": products, "productionAllowed": book["productionAllowed"]}


@router.get("")
def market_intelligence(db: DB):
    return outlook(db.scalar(text("SELECT ifarm.district_book()")))
