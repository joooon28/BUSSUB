"""Inspect the two Misa boarding stops and their planned routes without printing keys."""

from check_jamsil_buses import get, items


CASES = (
    ("광역버스", "미사강변2차푸르지오", {"9302", "9303", "9303-1", "9304"}),
    ("미사역", "미사강변리버스위트", {"50", "10", "1-4"}),
)


def main():
    for group, term, wanted in CASES:
        print(f"GROUP {group} STOP_SEARCH {term}")
        body = get("busstationservice", "getBusStationListv2", keyword=term)
        for stop in items(body, "busStationList"):
            print("STATION", stop.get("stationId"), stop.get("mobileNo"), stop.get("stationName"), stop.get("x"), stop.get("y"))
        for name in sorted(wanted):
            body = get("busrouteservice", "getBusRouteListv2", keyword=name)
            routes = [r for r in items(body, "busRouteList") if str(r.get("routeName")) == name]
            print("ROUTE_COUNT", name, len(routes))
            for route in routes:
                route_id = route.get("routeId")
                print("ROUTE", name, route_id, route.get("startStationName"), route.get("endStationName"))
                body = get("busrouteservice", "getBusRouteStationListv2", routeId=route_id)
                stops = items(body, "busRouteStationList")
                matches = [s for s in stops if term in str(s.get("stationName", ""))]
                for stop in matches:
                    station_id, seq = stop.get("stationId"), stop.get("stationSeq")
                    print("BOARD", name, station_id, seq, stop.get("mobileNo"), stop.get("stationName"))
                    arrival = get("busarrivalservice", "getBusArrivalItemv2", stationId=station_id, routeId=route_id, staOrder=seq)
                    for item in items(arrival, "busArrivalItem"):
                        print("ARRIVAL", name, {k: item.get(k) for k in ("predictTime1", "predictTime2", "remainSeatCnt1", "remainSeatCnt2", "flag", "routeDestName")})
                    if group == "미사역":
                        misa_stops = [s for s in stops if "미사역" in str(s.get("stationName", ""))]
                        for misa_stop in misa_stops:
                            print("MISA_STATION", name, misa_stop.get("stationSeq"), misa_stop.get("stationName"), "after_board", int(misa_stop.get("stationSeq", 0)) > int(seq))
                print("MATCH_COUNT", name, len(matches))


if __name__ == "__main__":
    main()
