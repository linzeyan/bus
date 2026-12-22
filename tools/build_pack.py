"""Build the app's static bus data pack from TDX.

Usage:  uv run tools/build_pack.py [--out Bus/Resources/BusPack.json] [--cache build/tdx]
Needs:  TDX_CLIENT_ID / TDX_CLIENT_SECRET in the environment (TDX member key).

The pack is index-based JSON so the app can load it with one Codable pass:
  stops:    [[uid, name, lat, lon], ...]
  routes:   [[uid, name], ...]
  patterns: [[routeIndex, direction, subRouteName, [stopIndex, ...], subRouteID, boarding], ...]
            boarding: [] or one flag per stop (1 board only, -1 alight only, 0 both)
  shapes:   [[routeIndex, direction, googleEncodedPolyline], ...]  (the road a bus drives;
            TDX keys shapes by route + direction, not sub-route, so legs slice them on device)
Ride-time estimates are derived on device, so tuning them never needs a new pack.
"""

import argparse
import datetime
import gzip
import json
import os
import ssl
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

CITIES = ("Taipei", "NewTaipei")
SERVICE_AREA = (24.67, 25.30, 121.28, 122.01)
TOKEN_URL = "https://tdx.transportdata.tw/auth/realms/TDXConnect/protocol/openid-connect/token"
API = "https://tdx.transportdata.tw/api/basic/"


def token() -> str:
    cid, sec = os.environ.get("TDX_CLIENT_ID"), os.environ.get("TDX_CLIENT_SECRET")
    if not cid or not sec:
        sys.exit("TDX_CLIENT_ID / TDX_CLIENT_SECRET are not set")
    body = urllib.parse.urlencode({"grant_type": "client_credentials", "client_id": cid, "client_secret": sec})
    req = urllib.request.Request(TOKEN_URL, body.encode(), {"content-type": "application/x-www-form-urlencoded"})
    return json.load(urllib.request.urlopen(req, timeout=60, context=TLS))["access_token"]


TLS = ssl.create_default_context()
TLS.verify_flags &= ~ssl.VERIFY_X509_STRICT


def in_area(x: dict) -> bool:
    south, north, west, east = SERVICE_AREA
    return any(
        south < s["StopPosition"]["PositionLat"] < north and west < s["StopPosition"]["PositionLon"] < east
        for s in x["Stops"]
    )


def fetch(tok: str, path: str):
    req = urllib.request.Request(
        API + path + "?%24format=JSON", headers={"authorization": f"Bearer {tok}", "accept-encoding": "gzip"}
    )
    # Member keys get 5 requests/minute; back off on 429 instead of failing the build.
    for wait in (0, 15, 30, 60, 120):
        time.sleep(wait)
        try:
            r = urllib.request.urlopen(req, timeout=180, context=TLS)
            raw = r.read()
            if r.headers.get("content-encoding") == "gzip":
                raw = gzip.decompress(raw)
            return json.loads(raw)
        except urllib.error.HTTPError as e:
            if e.code != 429:
                raise
    sys.exit(f"rate limited: {path}")


def build(sources: list, shape_sources: list = ()) -> dict:
    stops, stop_index = [], {}
    routes, route_index = [], {}
    patterns, seen = [], set()
    for x in sources:
        ruid = x["RouteUID"]
        if ruid not in route_index:
            route_index[ruid] = len(routes)
            routes.append([ruid, x["RouteName"]["Zh_tw"]])
        seq, boarding = [], []
        for s in sorted(x["Stops"], key=lambda s: s["StopSequence"]):
            uid = s["StopUID"]
            if uid not in stop_index:
                p = s["StopPosition"]
                stop_index[uid] = len(stops)
                stops.append([uid, s["StopName"]["Zh_tw"], round(p["PositionLat"], 6), round(p["PositionLon"], 6)])
            seq.append(stop_index[uid])
            boarding.append(s.get("StopBoarding") or 0)
        if not ruid.startswith("THB") or not any(boarding):
            boarding = []
        key = (ruid, x["SubRouteUID"], x["Direction"], tuple(seq))
        if len(seq) >= 2 and key not in seen:
            seen.add(key)
            patterns.append([route_index[ruid], x["Direction"], x["SubRouteName"]["Zh_tw"], seq, x["SubRouteID"], boarding])
    # Some route-directions carry several shapes; the longest covers every sub-route.
    best = {}
    for x in shape_sources:
        ri, enc = route_index.get(x["RouteUID"]), x.get("EncodedPolyline")
        if ri is None or not enc:
            continue
        key = (ri, int(x["Direction"]))
        if len(enc) > len(best.get(key, "")):
            best[key] = enc
    shapes = [[ri, d, enc] for (ri, d), enc in sorted(best.items())]
    return {"stops": stops, "routes": routes, "patterns": patterns, "shapes": shapes}


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default="Bus/Resources/BusPack.json")
    ap.add_argument("--cache", default="build/tdx")
    args = ap.parse_args()
    os.makedirs(args.cache, exist_ok=True)

    tok = None
    data = {"StopOfRoute": [], "Shape": []}
    for kind in data:
        for city in CITIES + ("InterCity",):
            path = os.path.join(args.cache, f"{kind.lower()}-{city}.json")
            # Same-day cache: re-running the build while iterating shouldn't burn the quota.
            if not os.path.exists(path) or time.time() - os.path.getmtime(path) > 12 * 3600:
                tok = tok or token()
                api = f"v2/Bus/{kind}/InterCity" if city == "InterCity" else f"v2/Bus/{kind}/City/{city}"
                with open(path, "w") as f:
                    json.dump(fetch(tok, api), f, ensure_ascii=False)
            with open(path) as f:
                data[kind].extend(json.load(f))

    sources = [x for x in data["StopOfRoute"] if not x["RouteUID"].startswith("THB") or in_area(x)]
    pack = build(sources, data["Shape"])
    pack = {"version": datetime.date.today().isoformat(), **pack}
    os.makedirs(os.path.dirname(args.out), exist_ok=True)
    with open(args.out, "w") as f:
        json.dump(pack, f, ensure_ascii=False, separators=(",", ":"))
    print(
        f"{args.out}: {len(pack['stops'])} stops, {len(pack['routes'])} routes, "
        f"{len(pack['patterns'])} patterns, {len(pack['shapes'])} shapes, {os.path.getsize(args.out) / 1e6:.2f} MB"
    )


if __name__ == "__main__":
    main()
