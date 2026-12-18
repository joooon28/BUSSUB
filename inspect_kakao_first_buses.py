"""List first boarding choices from Kakao without displaying API keys or home coordinates."""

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
    "start_x": values["TEST_ORIGIN_LONGITUDE"],
    "start_y": values["TEST_ORIGIN_LATITUDE"],
    "end_x": "126.941833179491",
    "end_y": "37.5499361284391",
})
result = subprocess.run(
    ["curl", "-fsS", "-m", "20", f"https://dapi.kakao.com/v2/routing/publictraffic?{query}",
     "-H", "Authorization: KakaoAK " + values["KAKAO_REST_API_KEY"]],
    capture_output=True, text=True, check=True,
)
data = json.loads(result.stdout)
if data.get("status") != "OK":
    raise SystemExit(f"Kakao status: {data.get('status')}")

for index, route in enumerate(data.get("routes", []), 1):
    first = next((step["properties"] for step in route["steps"]
                  if step["properties"].get("type") in ("BUS", "SUBWAY")), None)
    if first:
        print(index, route["properties"]["totalTime"] // 60, "min",
              first["type"], [vehicle.get("name") for vehicle in first.get("vehicles", [])],
              [stop.get("name") for stop in first.get("stops", [])[:1]])
