"""Find GBIS route/stop identities for Kakao's alternative Misa first-bus group."""

from check_jamsil_buses import get, items

TARGET_STOP = "센트리버.스타힐스.더샵리버포레"
for name in ("10", "87", "1-4", "81"):
    routes = items(get("busrouteservice", "getBusRouteListv2", keyword=name), "busRouteList")
    for route in routes:
        if str(route.get("routeName")) != name:
            continue
        route_id = route.get("routeId")
        stops = items(get("busrouteservice", "getBusRouteStationListv2", routeId=route_id), "busRouteStationList")
        for stop in stops:
            station_name = str(stop.get("stationName", ""))
            if TARGET_STOP in station_name:
                print("MATCH", name, route_id, stop.get("stationId"), stop.get("stationSeq"),
                      station_name, stop.get("mobileNo"))
