"""Plan public pickup stops. Only a requested road lookup may contact the operator's router."""
import math
import os
from urllib.parse import urlsplit

import httpx
from fastapi import HTTPException


def road_server():
    url = os.getenv("IFARM_ROAD_URL", "").rstrip("/")
    if not url:
        return ""
    u = urlsplit(url)
    if u.scheme != "https" or not u.hostname or u.username or u.password or u.query or u.fragment:
        return ""
    return url


def metres(a, b):
    lat1, lat2 = math.radians(a[0]), math.radians(b[0])
    h = math.sin((lat2 - lat1) / 2) ** 2 + math.cos(lat1) * math.cos(lat2) * math.sin(
        math.radians(b[1] - a[1]) / 2
    ) ** 2
    return 12742000 * math.asin(math.sqrt(min(1, h)))


def road_trip(path):
    server = road_server()
    if not server:
        raise HTTPException(403, "Road routing is disabled.")
    pairs = ";".join(f"{lon:.6f},{lat:.6f}" for lat, lon in path)
    try:
        response = httpx.get(
            server + "/route/v1/driving/" + pairs,
            params={"overview": "simplified", "geometries": "geojson"},
            timeout=6, follow_redirects=False,
        )
        response.raise_for_status()
        payload = response.json()
        if payload["code"] != "Ok":
            raise ValueError
        route = payload["routes"][0]
        distance, seconds = route["distance"], route["duration"]
        if not (0 <= distance <= 100000000 and 0 <= seconds <= 10000000):
            raise ValueError
        coords = route["geometry"]["coordinates"]
        if not 2 <= len(coords) <= 50000:
            raise ValueError
        points = []
        for lon, lat in coords:
            if not (-180 <= lon <= 180 and -90 <= lat <= 90):
                raise ValueError
            points.append([lat, lon])
        return points, distance, seconds
    except (httpx.HTTPError, ValueError, TypeError, IndexError, KeyError, OverflowError):
        raise HTTPException(502, "Road route unavailable. Try the local estimate.") from None


def plan_trip(origin, pins, returning, roads):
    # Co-located offers require one stop. Use the nearest remaining point,
    # breaking ties by coordinates so the order is reproducible.
    pending = {}
    for pin in pins:
        pending.setdefault((pin["lat"], pin["lon"]), []).append(pin)
    path = [origin]
    stops = []
    while pending:
        point = min(pending, key=lambda pt: (metres(path[-1], pt), pt))
        stops.append(pending.pop(point))
        path.append(point)
    if returning:
        path.append(origin)
    distance = sum(metres(a, b) for a, b in zip(path, path[1:]))
    seconds = None
    if roads:
        path, distance, seconds = road_trip(path)
    return {"stops": stops, "path": path, "metres": round(distance), "seconds": seconds,
            "returning": returning, "roads": roads}
