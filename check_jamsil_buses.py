"""Inspect GBIS route/stop/arrival data without exposing the API key."""

import json
import ssl
from pathlib import Path
from urllib.parse import quote, urlencode
from urllib.error import HTTPError
from urllib.request import urlopen


ROOT = Path(__file__).resolve().parent
CONTEXT = ssl.create_default_context(cafile="/etc/ssl/cert.pem")
ROUTES = {"9302", "9302-1", "9303", "9303-1"}


def key(service: str) -> str:
    name = (
        "GYEONGGI_BUS_ROUTE_SERVICE_KEY"
        if service == "busrouteservice"
        else "PUBLIC_DATA_SERVICE_KEY"
    )
    for line in (ROOT / ".env").read_text().splitlines():
        if line.startswith(f"{name}="):
            return line.split("=", 1)[1].strip().strip('"').strip("'")
    raise RuntimeError(f"{name} missing")


def get(service: str, operation: str, **params):
    query = urlencode({"format": "json", **params})
    url = f"https://apis.data.go.kr/6410000/{service}/v2/{operation}?{query}&serviceKey={quote(key(service), safe='')}"
    try:
        with urlopen(url, timeout=15, context=CONTEXT) as response:
            raw = response.read()
    except HTTPError as error:
        print(operation, params, "HTTP status:", error.code)
        return None
    try:
        data = json.loads(raw)
    except json.JSONDecodeError:
        print(operation, "non-JSON response:", raw[:180].decode(errors="replace"))
        return None
    response = data.get("response", {})
    header = response.get("msgHeader", {})
    print(operation, params, "result:", header.get("resultCode"), header.get("resultMessage"))
    return response.get("msgBody", {})


def items(body, name):
    value = body.get(name, []) if isinstance(body, dict) else []
    if isinstance(value, dict):
        return [value]
    return value or []


def main():
    found = {}
    for term in ("9302", "9303"):
        body = get("busrouteservice", "getBusRouteListv2", keyword=term)
        for route in items(body, "busRouteList"):
            if str(route.get("routeName")) in ROUTES:
                name = str(route["routeName"])
                found[name] = route["routeId"]
                print("ROUTE", name, route["routeId"], route.get("startStationName"), route.get("endStationName"))
    for name, route_id in found.items():
        body = get("busrouteservice", "getBusRouteStationListv2", routeId=route_id)
        stops = [s for s in items(body, "busRouteStationList") if "잠실" in str(s.get("stationName", ""))]
        for stop in stops:
            station_id = stop.get("stationId")
            seq = stop.get("stationSeq")
            print("STOP", name, station_id, seq, stop.get("mobileNo"), stop.get("stationName"), "coordinate", stop.get("x"), stop.get("y"))
            arrival = get("busarrivalservice", "getBusArrivalItemv2", stationId=station_id, routeId=route_id, staOrder=seq)
            for a in items(arrival, "busArrivalItem"):
                print("ARRIVAL", name, station_id, seq, {k: a.get(k) for k in ("predictTime1", "predictTime2", "remainSeatCnt1", "remainSeatCnt2", "flag", "routeDestName", "routeTypeCd")})


if __name__ == "__main__":
    main()
