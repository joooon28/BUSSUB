"""Inspect subway metadata without displaying secrets or coordinates."""

import json
import subprocess
from pathlib import Path
from urllib.parse import urlencode

root = Path(__file__).resolve().parent
values = {}
for line in (root / ".env").read_text().splitlines():
    if "=" in line and not line.lstrip().startswith("#"):
        name, value = line.split("=", 1)
        values[name.strip()] = value.strip().strip('"').strip("'")

query = urlencode({
    "start_x": "126.941833179491",
    "start_y": "37.5499361284391",
    "end_x": values["TEST_ORIGIN_LONGITUDE"],
    "end_y": values["TEST_ORIGIN_LATITUDE"],
})
result = subprocess.run(
    ["curl", "-fsS", "-m", "20", "https://dapi.kakao.com/v2/routing/publictraffic?" + query,
     "-H", "Authorization: KakaoAK " + values["KAKAO_REST_API_KEY"]],
    capture_output=True, text=True, check=True,
)
data = json.loads(result.stdout)

if data.get("status") != "OK":
    raise SystemExit("Kakao route response unavailable")

for index, route in enumerate(data.get("routes", []), 1):
    for step in route.get("steps", []):
        properties = step.get("properties", {})
        if properties.get("type") != "SUBWAY":
            continue
        vehicles = [item.get("name") for item in properties.get("vehicles", [])]
        if any(name == "2" or "2호선" in (name or "") for name in vehicles):
            stops = [item.get("name") for item in properties.get("stops", [])]
            print(index, vehicles, properties.get("guidance"), stops[:2], stops[-2:])
