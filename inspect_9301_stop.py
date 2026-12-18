"""Check GBIS identity of 9301 at the Misa boarding stop, without printing keys."""

from check_jamsil_buses import get, items

routes = items(get("busrouteservice", "getBusRouteListv2", keyword="9301"), "busRouteList")
for route in routes:
    if str(route.get("routeName")) != "9301":
        continue
    route_id = route.get("routeId")
    stops = items(get("busrouteservice", "getBusRouteStationListv2", routeId=route_id), "busRouteStationList")
    for stop in stops:
        if "미사강변2차푸르지오" in str(stop.get("stationName", "")):
            print("MATCH", route_id, stop.get("stationId"), stop.get("stationSeq"),
                  stop.get("stationName"), stop.get("mobileNo"))
