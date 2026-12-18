"""Check the GBIS arrival API without printing or storing the service key."""

import json
import ssl
from pathlib import Path
from urllib.parse import quote, urlencode
from urllib.request import urlopen


ROOT = Path(__file__).resolve().parent


def load_key() -> str:
    for line in (ROOT / ".env").read_text().splitlines():
        if line.startswith("PUBLIC_DATA_SERVICE_KEY="):
            return line.split("=", 1)[1].strip().strip('"').strip("'")
    raise RuntimeError("PUBLIC_DATA_SERVICE_KEY is missing")


def main() -> None:
    key = load_key()
    if not key:
        raise RuntimeError("PUBLIC_DATA_SERVICE_KEY is empty")
    # Official GBIS documentation example. Replace these IDs after selecting
    # the exact Jamsil boarding stop and direction.
    params = urlencode({
        "format": "json",
        "stationId": "200000177",
        "routeId": "200000037",
        "staOrder": "19",
    })
    url = (
        "https://apis.data.go.kr/6410000/busarrivalservice/v2/"
        f"getBusArrivalItemv2?{params}&serviceKey={quote(key, safe='')}"
    )
    context = ssl.create_default_context(cafile="/etc/ssl/cert.pem")
    with urlopen(url, timeout=15, context=context) as response:
        body = response.read()
        print("HTTP status:", response.status)
    try:
        data = json.loads(body)
    except json.JSONDecodeError:
        print("Response type: non-JSON")
        print("Response preview:", body[:300].decode("utf-8", errors="replace"))
        return
    print("Response:", json.dumps(data, ensure_ascii=False)[:2000])


if __name__ == "__main__":
    main()
