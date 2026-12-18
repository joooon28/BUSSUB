"""Generate a local Swift source file from .env without printing the key."""

import json
from pathlib import Path

root = Path(__file__).resolve().parent
values = {}
for line in (root / ".env").read_text().splitlines():
    if "=" in line and not line.lstrip().startswith("#"):
        name, value = line.split("=", 1)
        values[name.strip()] = value.strip().strip('"').strip("'")

key = values.get("PUBLIC_DATA_SERVICE_KEY", "")
if not key:
    raise SystemExit("PUBLIC_DATA_SERVICE_KEY is missing in .env")
kakao_key = values.get("KAKAO_REST_API_KEY", "")
seoul_subway_key = values.get("SEOUL_SUBWAY_API_KEY", "")
seoul_bus_key = values.get("SEOUL_BUS_ARRIVAL_API_KEY", "")
test_origin_latitude = values.get("TEST_ORIGIN_LATITUDE", "")
test_origin_longitude = values.get("TEST_ORIGIN_LONGITUDE", "")

target = root / "BusSubwayApp" / "LocalSecrets.swift"
target.write_text(
    "// Generated locally. Do not commit.\n"
    "enum LocalSecrets {\n"
    f"    static let gyeonggiBusArrivalKey = {json.dumps(key, ensure_ascii=False)}\n"
    f"    static let kakaoRestAPIKey = {json.dumps(kakao_key, ensure_ascii=False)}\n"
    f"    static let seoulSubwayAPIKey = {json.dumps(seoul_subway_key, ensure_ascii=False)}\n"
    f"    static let seoulBusArrivalKey = {json.dumps(seoul_bus_key, ensure_ascii=False)}\n"
    f"    static let testOriginLatitude = {json.dumps(test_origin_latitude)}\n"
    f"    static let testOriginLongitude = {json.dumps(test_origin_longitude)}\n"
    "}\n"
)
print(f"Created {target.name} (key not displayed)")
