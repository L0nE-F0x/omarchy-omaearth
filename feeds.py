#!/usr/bin/env python3
"""OmaEarth 3.0 live feeds & on-demand location enrichment.

  feeds.py [--no-cache] quakes|quakes_week|iss|eonet|gdacs|aurora|conflict
  feeds.py [--no-cache] flights LAT LON [RADIUS_NM]
  feeds.py [--no-cache] weather LAT LON
  feeds.py [--no-cache] enrich LAT LON [QUERY] [WIKIDATA]

Prints one JSON object: {"layer", "ok", "items": [...], "error"?, "kp"?}.
No API keys; every source is free, public, and HTTPS with bounded reads.
"""
from concurrent.futures import ThreadPoolExecutor
import csv, hashlib, io, json, math, os, re, sys, time, urllib.request, urllib.parse, zipfile
from datetime import datetime, timedelta, timezone

import cache_control

UA = "OmaEarth/3.0 (Omarchy shell 3D globe; https://omarchy.org)"
CACHE = str(cache_control.CACHE_ROOT)
TTL = {
    "quakes": 240, "quakes_week": 600, "iss": 8, "eonet": 540,
    "gdacs": 540, "aurora": 300, "conflict": 840, "flights": 20,
    "weather": 540, "enrich": 3600,
}
MAX_BYTES = 8 * 1024 * 1024
TAG_RE = re.compile(r"<[^>]*>")


def clean_str(s, limit=240):
    t = TAG_RE.sub("", str(s or ""))
    t = re.sub(r"[\x00-\x1f\x7f]", " ", t)
    t = re.sub(r"(?:,\s*){2,}", ", ", t)
    t = re.sub(r"\s+", " ", t).strip(" ,·")
    if len(t) > limit:
        t = t[: limit - 1] + "…"
    return t


def clean_url(u):
    s = str(u or "").strip()
    if s.startswith(("https://", "http://")) and not any(c in s for c in " <>\"'{}"):
        return s[:512]
    return ""


def valid_coord(lon, lat):
    try:
        lo, la = float(lon), float(lat)
    except (TypeError, ValueError):
        return None
    if not (math.isfinite(lo) and math.isfinite(la)):
        return None
    if -180.0 <= lo <= 180.0 and -90.0 <= la <= 90.0:
        return lo, la
    return None


def get(url, timeout=16):
    req = urllib.request.Request(url, headers={"User-Agent": UA})
    with urllib.request.urlopen(req, timeout=timeout) as r:
        data = r.read(MAX_BYTES + 1)
        if len(data) > MAX_BYTES:
            raise ValueError("response too large")
        return data


def iso_ms(s):
    try:
        return int(datetime.fromisoformat(str(s).replace("Z", "+00:00")).timestamp() * 1000)
    except Exception:
        return 0


def _parse_usgs(url):
    d = json.loads(get(url))
    out = []
    for f in d.get("features", [])[:500]:
        p = f.get("properties") or {}
        c = (f.get("geometry") or {}).get("coordinates") or []
        if len(c) < 2:
            continue
        pt = valid_coord(c[0], c[1])
        if not pt:
            continue
        mag = float(p.get("mag") or 0)
        depth = float(c[2]) if len(c) > 2 and c[2] is not None else None
        out.append({
            "id": clean_str(f.get("id"), 64),
            "lon": pt[0], "lat": pt[1],
            "title": "M%.1f earthquake" % mag,
            "sub": clean_str(p.get("place")),
            "time": int(p.get("time") or 0),
            "mag": mag,
            "depth": depth,
            "cat": "quake",
            "url": clean_url(p.get("url")),
            "source": "USGS",
        })
    return out, {}


def quakes():
    return _parse_usgs("https://earthquake.usgs.gov/earthquakes/feed/v1.0/summary/2.5_day.geojson")


def quakes_week():
    return _parse_usgs("https://earthquake.usgs.gov/earthquakes/feed/v1.0/summary/4.5_week.geojson")


def _propagate_gp(gp, ts_sec):
    """Analytical Keplerian + secular J2 propagation from CelesTrak OMM/GP JSON."""
    ep_s = str(gp["EPOCH"])
    if not ep_s.endswith("Z") and "+" not in ep_s:
        ep_s += "+00:00"
    ep = datetime.fromisoformat(ep_s).timestamp()
    dt = ts_sec - ep

    mu = 398600.4418
    re = 6378.137
    j2 = 1.08262668e-3
    n0 = float(gp["MEAN_MOTION"]) * 2.0 * math.pi / 86400.0
    a = (mu / (n0 * n0)) ** (1.0 / 3.0)
    e = float(gp["ECCENTRICITY"])
    inc = math.radians(float(gp["INCLINATION"]))
    p = a * (1.0 - e * e)
    k_j2 = 1.5 * n0 * j2 * (re / p) ** 2

    raan = math.radians(float(gp["RA_OF_ASC_NODE"])) - k_j2 * math.cos(inc) * dt
    argp = math.radians(float(gp["ARG_OF_PERICENTER"])) + 0.5 * k_j2 * (5.0 * math.cos(inc) ** 2 - 1.0) * dt
    m = (math.radians(float(gp["MEAN_ANOMALY"])) + n0 * dt) % (2.0 * math.pi)

    ecc_anom = m
    for _ in range(7):
        f_val = ecc_anom - e * math.sin(ecc_anom) - m
        f_drv = 1.0 - e * math.cos(ecc_anom)
        ecc_anom -= f_val / max(1e-12, f_drv)

    nu = 2.0 * math.atan2(math.sqrt(1.0 + e) * math.sin(ecc_anom * 0.5),
                          math.sqrt(1.0 - e) * math.cos(ecc_anom * 0.5))
    r = a * (1.0 - e * math.cos(ecc_anom))
    u = argp + nu

    x_eci = r * (math.cos(raan) * math.cos(u) - math.sin(raan) * math.sin(u) * math.cos(inc))
    y_eci = r * (math.sin(raan) * math.cos(u) + math.cos(raan) * math.sin(u) * math.cos(inc))
    z_eci = r * (math.sin(u) * math.sin(inc))

    jd = ts_sec / 86400.0 + 2440587.5
    d_j2000 = jd - 2451545.0
    gmst = math.radians(((18.697374558 + 24.06570982441908 * d_j2000) % 24.0) * 15.0)
    x_ecf = x_eci * math.cos(gmst) + y_eci * math.sin(gmst)
    y_ecf = -x_eci * math.sin(gmst) + y_eci * math.cos(gmst)

    lon = math.degrees(math.atan2(y_ecf, x_ecf))
    lat = math.degrees(math.asin(max(-1.0, min(1.0, z_eci / r))))
    alt_km = r - 6371.0
    vel_kmh = math.sqrt(max(0.0, mu * (2.0 / r - 1.0 / a))) * 3600.0
    return lon, lat, alt_km, vel_kmh


def _fetch_iss_fallback():
    now = json.loads(get("https://api.wheretheiss.at/v1/satellites/25544", 10))
    pt = valid_coord(now.get("longitude"), now.get("latitude"))
    if not pt:
        raise ValueError("invalid ISS coordinates")
    t0 = int(now["timestamp"])
    alt_km = float(now.get("altitude") or 420)
    vel = int(now.get("velocity") or 27600)
    vis = clean_str(now.get("visibility"), 32)
    return [{
        "id": "iss",
        "lon": pt[0], "lat": pt[1],
        "title": "International Space Station",
        "sub": "%d km up · %s km/h · %s" % (round(alt_km), "{:,}".format(vel), vis),
        "time": t0 * 1000,
        "mag": alt_km,
        "cat": "iss",
        "url": "https://wheretheiss.at/",
        "source": "wheretheiss.at",
        "track": [],
    }], {}


def iss():
    targets = {
        25544: ("iss", "International Space Station", "iss", "https://celestrak.org/NORAD/elements/gp.php?CATNR=25544"),
        48274: ("css-tianhe", "Tiangong Space Station (CSS)", "sat", "https://celestrak.org/NORAD/elements/gp.php?CATNR=48274"),
        20580: ("hst", "Hubble Space Telescope", "sat", "https://celestrak.org/NORAD/elements/gp.php?CATNR=20580"),
    }
    try:
        with ThreadPoolExecutor(max_workers=2) as ex:
            f_st = ex.submit(get, "https://celestrak.org/NORAD/elements/gp.php?GROUP=stations&FORMAT=json", 10)
            f_hst = ex.submit(get, "https://celestrak.org/NORAD/elements/gp.php?CATNR=20580&FORMAT=json", 10)
            rows = json.loads(f_st.result())
            try:
                rows.extend(json.loads(f_hst.result()))
            except Exception:
                pass
    except Exception:
        return _fetch_iss_fallback()

    t0 = time.time()
    out = []
    seen_norad = set()
    for gp in rows:
        try:
            norad = int(gp.get("NORAD_CAT_ID") or 0)
        except (TypeError, ValueError):
            continue
        if norad not in targets or norad in seen_norad:
            continue
        seen_norad.add(norad)
        sid, name, cat, url = targets[norad]
        try:
            lon, lat, alt_km, vel_kmh = _propagate_gp(gp, t0)
        except Exception:
            continue
        pt = valid_coord(lon, lat)
        if not pt:
            continue
        track = []
        if norad == 25544:
            for k in range(-15, 16):
                tk = t0 + k * 180.0
                lo, la, _, _ = _propagate_gp(gp, tk)
                tpt = valid_coord(lo, la)
                if tpt:
                    track.append([tpt[0], tpt[1], int(tk * 1000)])
        out.append({
            "id": sid,
            "lon": pt[0], "lat": pt[1],
            "title": name,
            "sub": "%d km alt · %s km/h · inc %.1f°" % (round(alt_km), "{:,}".format(round(vel_kmh)), float(gp.get("INCLINATION") or 0)),
            "time": int(t0 * 1000),
            "mag": alt_km,
            "cat": cat,
            "url": url,
            "source": "CelesTrak GP",
            "track": track,
        })

    if not out:
        return _fetch_iss_fallback()
    # Keep ISS first so track/footprint logic in EarthView stays primary
    out.sort(key=lambda it: 0 if it["id"] == "iss" else 1)
    return out, {}


EONET_CAT = {
    "wildfires": "fire", "volcanoes": "volcano", "severeStorms": "storm", "floods": "flood",
    "earthquakes": "quake", "drought": "drought", "dustHaze": "dust", "landslides": "landslide",
    "seaLakeIce": "ice", "snow": "snow", "tempExtremes": "heat", "waterColor": "water", "manmade": "manmade"
}


def eonet():
    d = json.loads(get("https://eonet.gsfc.nasa.gov/api/v3/events?status=open&days=30&limit=400"))
    out = []
    for e in d.get("events", []):
        geo = [g for g in e.get("geometry", []) if g.get("type") == "Point"]
        if not geo:
            continue
        g = geo[-1]
        coords = g.get("coordinates") or []
        if len(coords) < 2:
            continue
        pt = valid_coord(coords[0], coords[1])
        if not pt:
            continue
        cid = (e.get("categories") or [{}])[0].get("id", "")
        mag = g.get("magnitudeValue")
        sub = clean_str((e["categories"][0].get("title", "") if e.get("categories") else ""), 80)
        if mag:
            sub += " · %s %s" % ("{:,}".format(mag) if isinstance(mag, (int, float)) else clean_str(mag, 24), clean_str(g.get("magnitudeUnit"), 24))
        src = (e.get("sources") or [{}])[0]
        src_id = clean_str(src.get("id"), 32)
        out.append({
            "id": clean_str(e.get("id"), 64),
            "lon": pt[0], "lat": pt[1],
            "title": clean_str(e.get("title"), 140),
            "sub": clean_str(sub, 160),
            "time": iso_ms(g.get("date")),
            "mag": 0,
            "cat": EONET_CAT.get(cid, "other"),
            "url": clean_url(src.get("url") or e.get("link")),
            "source": "NASA EONET" + (" / " + src_id if src_id else ""),
        })
    return out, {}


GDACS_CAT = {"TC": "cyclone", "FL": "flood", "DR": "drought", "VO": "volcano", "WF": "fire", "EQ": "quake"}


def gdacs():
    today = datetime.now(timezone.utc).date()
    url = ("https://www.gdacs.org/gdacsapi/api/events/geteventlist/SEARCH?eventlist=TC;FL;DR;VO;WF;EQ"
           "&alertlevel=Orange;Red&fromdate=%s&todate=%s" % (today - timedelta(days=14), today))
    d = json.loads(get(url))
    out = []
    for f in d.get("features", [])[:300]:
        p = f.get("properties") or {}
        c = (f.get("geometry") or {}).get("coordinates") or []
        if len(c) < 2:
            continue
        pt = valid_coord(c[0], c[1])
        if not pt:
            continue
        lvl = clean_str(p.get("alertlevel"), 16)
        country = clean_str(p.get("country"), 120)
        title = clean_str(p.get("name") or p.get("eventname"), 140)
        out.append({
            "id": "gdacs-%s-%s" % (clean_str(p.get("eventtype"), 8), clean_str(p.get("eventid"), 32)),
            "lon": pt[0], "lat": pt[1],
            "title": title,
            "sub": clean_str("%s alert · %s" % (lvl, country), 160),
            "time": iso_ms(p.get("todate") or p.get("fromdate")),
            "mag": 2 if lvl == "Red" else 1,
            "cat": GDACS_CAT.get(p.get("eventtype"), "other"),
            "level": lvl,
            "url": clean_url((p.get("url") or {}).get("report", "") if isinstance(p.get("url"), dict) else ""),
            "source": "GDACS",
        })
    return out, {}


def aurora():
    def _get_json(u):
        return json.loads(get(u, 15))
    with ThreadPoolExecutor(max_workers=2) as ex:
        f_kp = ex.submit(_get_json, "https://services.swpc.noaa.gov/products/noaa-planetary-k-index.json")
        f_ov = ex.submit(_get_json, "https://services.swpc.noaa.gov/json/ovation_aurora_latest.json")
        kp_rows = f_kp.result()
        ov = f_ov.result()
    kp = 0.0
    kp_time = 0
    for row in reversed(kp_rows[1:]):
        try:
            kp = float(row[1])
            kp_time = iso_ms(str(row[0]).replace(" ", "T") + "Z")
            break
        except Exception:
            continue
    g_scale = "G5 Extreme" if kp >= 9 else ("G4 Severe" if kp >= 8 else ("G3 Strong" if kp >= 7 else ("G2 Moderate" if kp >= 6 else ("G1 Minor" if kp >= 5 else "Quiet"))))
    obs_ms = iso_ms(ov.get("Observation Time")) or kp_time or int(time.time() * 1000)

    sectors = {}
    for entry in ov.get("coordinates", []):
        if len(entry) < 3:
            continue
        lon_raw, lat_raw, prob = entry[0], entry[1], entry[2]
        if prob < 15 or (-45 < lat_raw < 45):
            continue
        lon = ((float(lon_raw) + 180.0) % 360.0) - 180.0
        pt = valid_coord(lon, lat_raw)
        if not pt:
            continue
        hemi = "N" if pt[1] >= 0 else "S"
        sec = (hemi, int((pt[0] + 180.0) // 24.0))
        prev = sectors.get(sec)
        if not prev or prob > prev[2]:
            sectors[sec] = (pt[0], pt[1], int(prob))

    out = []
    for (hemi, sec), (lon, lat, prob) in sorted(sectors.items(), key=lambda kv: -kv[1][2])[:24]:
        out.append({
            "id": "aurora-%s-%d" % (hemi, sec),
            "lon": lon, "lat": lat,
            "title": "%s Aurora Oval (%d%%)" % ("Northern" if hemi == "N" else "Southern", prob),
            "sub": "Kp %.1f (%s) · NOAA SWPC OVATION" % (kp, g_scale),
            "time": obs_ms,
            "mag": prob,
            "cat": "aurora",
            "url": "https://www.swpc.noaa.gov/products/aurora-30-minute-forecast",
            "source": "NOAA SWPC",
        })
    return out, {"kp": round(kp, 2), "scale": g_scale}


ROOT = {"18": "Assault", "19": "Fighting", "20": "Mass violence"}


def _fetch_gdelt_zip(url):
    try:
        return get(url, 20)
    except Exception:
        return None


def conflict():
    last = get("https://data.gdeltproject.org/gdeltv2/lastupdate.txt", 15).decode(errors="replace").split()
    url = [u for u in last if u.endswith(".export.CSV.zip")][0]
    stamp = datetime.strptime(url.rsplit("/", 1)[1][:14], "%Y%m%d%H%M%S")
    files = []
    for k in range(8):
        s = (stamp - timedelta(minutes=15 * k)).strftime("%Y%m%d%H%M%S")
        files.append("https://data.gdeltproject.org/gdeltv2/%s.export.CSV.zip" % s)

    with ThreadPoolExecutor(max_workers=4) as ex:
        blobs = list(ex.map(_fetch_gdelt_zip, files))

    agg = {}
    for blob in blobs:
        if not blob:
            continue
        try:
            z = zipfile.ZipFile(io.BytesIO(blob))
        except Exception:
            continue
        with z.open(z.namelist()[0]) as fh:
            for row in csv.reader(io.TextIOWrapper(fh, "utf-8", errors="replace"), delimiter="\t"):
                if len(row) < 61 or row[28] not in ROOT or row[51] in ("", "0", "1"):
                    continue
                pt = valid_coord(row[57], row[56])
                if not pt:
                    continue
                lon, lat = pt
                key = (round(lat, 1), round(lon, 1))
                a = agg.get(key)
                if not a:
                    a = agg[key] = {
                        "lat": lat, "lon": lon, "name": clean_str(row[52], 100),
                        "n": 0, "mentions": 0, "kinds": {}, "url": clean_url(row[60]), "time": row[59]
                    }
                a["n"] += 1
                try:
                    a["mentions"] += int(row[31] or 0)
                except ValueError:
                    pass
                a["kinds"][ROOT[row[28]]] = a["kinds"].get(ROOT[row[28]], 0) + 1
                if row[59] > a["time"]:
                    a["time"], a["url"] = row[59], clean_url(row[60])
    items = sorted(agg.values(), key=lambda a: -a["mentions"])[:150]
    out = []
    for a in items:
        kinds = ", ".join("%s %d" % kv for kv in sorted(a["kinds"].items(), key=lambda kv: -kv[1]))
        try:
            t = int(datetime.strptime(a["time"], "%Y%m%d%H%M%S").replace(tzinfo=timezone.utc).timestamp() * 1000)
        except ValueError:
            t = 0
        out.append({
            "id": "gdelt-%s,%s" % (round(a["lat"], 1), round(a["lon"], 1)),
            "lon": a["lon"], "lat": a["lat"],
            "title": a["name"] or "Reported violence",
            "sub": clean_str("%d reports (%s) · %d mentions · news-derived, approximate" % (a["n"], kinds, a["mentions"]), 180),
            "time": t,
            "mag": a["mentions"],
            "cat": "conflict",
            "url": a["url"],
            "source": "GDELT (news-derived)",
        })
    return out, {}


def flights(lat, lon, rad_nm=250):
    pt = valid_coord(lon, lat)
    if not pt:
        raise ValueError("invalid coordinates")
    try:
        r_nm = max(40, min(250, int(float(rad_nm))))
    except (TypeError, ValueError):
        r_nm = 250

    out = []
    now_ms = int(time.time() * 1000)
    try:
        u = "https://api.adsb.lol/v2/point/%.4f/%.4f/%d" % (pt[1], pt[0], r_nm)
        d = json.loads(get(u, 10))
        for ac in d.get("ac", []):
            apt = valid_coord(ac.get("lon"), ac.get("lat"))
            if not apt:
                continue
            alt = ac.get("alt_baro")
            if alt == "ground":
                continue
            call = clean_str(ac.get("flight") or ac.get("r") or ac.get("hex"), 24)
            atype = clean_str(ac.get("t"), 16)
            reg = clean_str(ac.get("r"), 16)
            gs = ac.get("gs")
            hdg = float(ac.get("track") or 0.0) % 360.0
            bits = []
            if atype:
                bits.append(atype)
            if reg and reg != call:
                bits.append(reg)
            if isinstance(alt, (int, float)) and alt > 0:
                bits.append("%s ft (%s m)" % ("{:,}".format(int(alt)), "{:,}".format(round(alt * 0.3048))))
            if isinstance(gs, (int, float)) and gs > 0:
                bits.append("%d kt (%d km/h)" % (round(gs), round(gs * 1.852)))
            out.append({
                "id": "flt-" + clean_str(ac.get("hex") or call, 24),
                "lon": apt[0], "lat": apt[1],
                "title": call or "Aircraft",
                "sub": clean_str(" · ".join(bits) if bits else "Live ADS-B", 160),
                "time": now_ms,
                "mag": float(alt) if isinstance(alt, (int, float)) else 0.0,
                "hdg": round(hdg, 1),
                "cat": "flight",
                "url": "",
                "source": "adsb.lol ADS-B",
            })
            if len(out) >= 140:
                break
        if out:
            return out, {}
    except Exception:
        out = []

    # OpenSky fallback bounding box
    d_deg = min(8.0, r_nm / 60.0)
    lam0, lam1 = max(-89.0, pt[1] - d_deg), min(89.0, pt[1] + d_deg)
    cos_l = max(0.25, math.cos(math.radians(pt[1])))
    lom0 = pt[0] - d_deg / cos_l
    lom1 = pt[0] + d_deg / cos_l
    ou = "https://opensky-network.org/api/states/all?lamin=%.3f&lomin=%.3f&lamax=%.3f&lomax=%.3f" % (lam0, lom0, lam1, lom1)
    od = json.loads(get(ou, 12))
    for st in (od.get("states") or []):
        if len(st) < 11 or st[8]:
            continue
        apt = valid_coord(st[5], st[6])
        if not apt:
            continue
        call = clean_str(st[1] or st[0], 24)
        cntry = clean_str(st[2], 40)
        alt_m = st[7] or 0
        vel_ms = st[9] or 0
        hdg = float(st[10] or 0.0) % 360.0
        sub = " · ".join(x for x in (cntry, "%d m" % round(alt_m) if alt_m else "", "%d km/h" % round(vel_ms * 3.6) if vel_ms else "") if x)
        out.append({
            "id": "flt-" + clean_str(st[0], 24),
            "lon": apt[0], "lat": apt[1],
            "title": call or "Aircraft",
            "sub": clean_str(sub or "OpenSky ADS-B", 160),
            "time": now_ms,
            "mag": float(alt_m),
            "hdg": round(hdg, 1),
            "cat": "flight",
            "url": "",
            "source": "OpenSky",
        })
        if len(out) >= 140:
            break
    return out, {}


def weather(lat, lon):
    pt = valid_coord(lon, lat)
    if not pt:
        raise ValueError("invalid coordinates")
    q_fc = urllib.parse.urlencode({
        "latitude": "%.4f" % pt[1], "longitude": "%.4f" % pt[0], "timezone": "auto",
        "current": "temperature_2m,apparent_temperature,weather_code,is_day,wind_speed_10m,wind_direction_10m,relative_humidity_2m,uv_index,surface_pressure",
        "daily": "weather_code,temperature_2m_max,temperature_2m_min,sunrise,sunset",
        "forecast_days": 4,
    })
    q_aq = urllib.parse.urlencode({
        "latitude": "%.4f" % pt[1], "longitude": "%.4f" % pt[0],
        "current": "us_aqi,pm2_5",
    })

    def _get_json(u):
        return json.loads(get(u, 12))

    with ThreadPoolExecutor(max_workers=2) as ex:
        f_fc = ex.submit(_get_json, "https://api.open-meteo.com/v1/forecast?" + q_fc)
        f_aq = ex.submit(_get_json, "https://air-quality-api.open-meteo.com/v1/air-quality?" + q_aq)
        d = f_fc.result()
        try:
            aq = f_aq.result().get("current", {})
        except Exception:
            aq = {}

    c, dd = d.get("current", {}), d.get("daily", {})
    days = []
    dates = dd.get("time") or []
    codes = dd.get("weather_code") or []
    maxs = dd.get("temperature_2m_max") or []
    mins = dd.get("temperature_2m_min") or []
    for i in range(min(4, len(dates))):
        days.append({
            "date": clean_str(dates[i], 16),
            "code": codes[i] if i < len(codes) else None,
            "max": maxs[i] if i < len(maxs) else None,
            "min": mins[i] if i < len(mins) else None,
        })
    sr = (dd.get("sunrise") or [""])[0]
    ss = (dd.get("sunset") or [""])[0]
    return [{
        "temp": c.get("temperature_2m"),
        "feels": c.get("apparent_temperature"),
        "code": c.get("weather_code"),
        "isDay": bool(c.get("is_day")),
        "wind": c.get("wind_speed_10m"),
        "windDir": c.get("wind_direction_10m"),
        "humidity": c.get("relative_humidity_2m"),
        "uv": c.get("uv_index"),
        "pressure": c.get("surface_pressure"),
        "aqi": aq.get("us_aqi"),
        "pm25": aq.get("pm2_5"),
        "max": (dd.get("temperature_2m_max") or [None])[0],
        "min": (dd.get("temperature_2m_min") or [None])[0],
        "sunrise": clean_str(str(sr).split("T")[-1], 10) if sr else "",
        "sunset": clean_str(str(ss).split("T")[-1], 10) if ss else "",
        "tz": clean_str(d.get("timezone"), 64),
        "source": "Open-Meteo",
    }], {}


def _safe_thumb(raw):
    u = clean_url(raw)
    if not u:
        return ""
    try:
        p = urllib.parse.urlparse(u)
        if p.scheme == "https" and (p.hostname or "").lower() == "upload.wikimedia.org":
            return u
    except Exception:
        pass
    return ""


def _wiki_summary(title):
    if not title:
        return None
    slug = urllib.parse.quote(title.replace(" ", "_"), safe="()_-'.")
    u = "https://en.wikipedia.org/api/rest_v1/page/summary/" + slug
    try:
        d = json.loads(get(u, 8))
    except Exception:
        return None
    if d.get("type") == "disambiguation" or not d.get("extract"):
        return None
    return {
        "title": clean_str(d.get("title"), 100),
        "desc": clean_str(d.get("description"), 120),
        "extract": clean_str(d.get("extract"), 420),
        "thumb": _safe_thumb(((d.get("thumbnail") or {}).get("source"))),
        "url": clean_url(((d.get("content_urls") or {}).get("desktop") or {}).get("page")),
    }


def enrich(lat, lon, query="", wikidata=""):
    pt = valid_coord(lon, lat)
    if not pt:
        raise ValueError("invalid coordinates")

    q_clean = clean_str(query, 100)
    # Ignore raw coordinate pin titles as Wikipedia page titles
    if re.match(r"^[+-]?\d", q_clean) or "°" in q_clean:
        q_clean = ""

    def _nom():
        u = "https://nominatim.openstreetmap.org/reverse?format=jsonv2&lat=%.5f&lon=%.5f&zoom=13&accept-language=en" % (pt[1], pt[0])
        return json.loads(get(u, 8))

    def _elev():
        u = "https://api.open-meteo.com/v1/elevation?latitude=%.4f&longitude=%.4f" % (pt[1], pt[0])
        return json.loads(get(u, 8))

    def _marine():
        u = "https://marine-api.open-meteo.com/v1/marine?latitude=%.4f&longitude=%.4f&current=wave_height,wave_period,wave_direction,sea_surface_temperature" % (pt[1], pt[0])
        return json.loads(get(u, 8))

    def _geosearch():
        params = urllib.parse.urlencode({
            "action": "query",
            "list": "geosearch",
            "gscoord": "%.5f|%.5f" % (pt[1], pt[0]),
            "gsradius": "10000",
            "gslimit": "6",
            "format": "json",
        })
        return json.loads(get("https://en.wikipedia.org/w/api.php?" + params, 8))

    with ThreadPoolExecutor(max_workers=4) as ex:
        f_nom = ex.submit(_nom)
        f_elev = ex.submit(_elev)
        f_mar = ex.submit(_marine)
        f_geo = ex.submit(_geosearch)
        f_sum = ex.submit(_wiki_summary, q_clean) if q_clean else None

        try:
            nom = f_nom.result()
        except Exception:
            nom = {}
        try:
            el = f_elev.result()
        except Exception:
            el = {}
        try:
            mar = f_mar.result()
        except Exception:
            mar = {}
        try:
            gs = (f_geo.result().get("query") or {}).get("geosearch") or []
        except Exception:
            gs = []
        wsum = f_sum.result() if f_sum else None

    addr = nom.get("address") or {}
    place_name = clean_str(
        nom.get("name") or addr.get("island") or addr.get("village") or
        addr.get("town") or addr.get("city") or addr.get("county") or
        addr.get("state") or addr.get("country"),
        90,
    )
    place_sub = clean_str(
        " · ".join(dict.fromkeys(clean_str(x, 60) for x in (
            addr.get("island"), addr.get("village") or addr.get("town") or addr.get("city"),
            addr.get("state"), addr.get("country")
        ) if x and x != place_name)),
        140,
    )

    if not wsum and gs:
        for hit in gs[:2]:
            wsum = _wiki_summary(hit.get("title", ""))
            if wsum:
                break
    if not wsum and place_name:
        wsum = _wiki_summary(place_name)

    elev_vals = el.get("elevation") or []
    elev_m = elev_vals[0] if elev_vals and isinstance(elev_vals[0], (int, float)) else None

    mc = mar.get("current") or {}
    marine = None
    if mc.get("wave_height") is not None or mc.get("sea_surface_temperature") is not None:
        marine = {
            "waveM": mc.get("wave_height"),
            "periodS": mc.get("wave_period"),
            "dir": mc.get("wave_direction"),
            "seaTempC": mc.get("sea_surface_temperature"),
        }

    nearby = []
    main_title = (wsum or {}).get("title", "")
    for hit in gs:
        t = clean_str(hit.get("title"), 80)
        if not t or t == main_title:
            continue
        hp = valid_coord(hit.get("lon"), hit.get("lat"))
        if not hp:
            continue
        nearby.append({"title": t, "distM": int(hit.get("dist") or 0), "lon": hp[0], "lat": hp[1]})
        if len(nearby) >= 4:
            break

    return [{
        "placeName": place_name,
        "placeSub": place_sub,
        "elevM": elev_m,
        "marine": marine,
        "wiki": wsum,
        "nearby": nearby,
    }], {}


LAYERS = {
    "quakes": quakes,
    "quakes_week": quakes_week,
    "iss": iss,
    "eonet": eonet,
    "gdacs": gdacs,
    "aurora": aurora,
    "conflict": conflict,
}


def main():
    cache_control.maintain(startup=True)
    args = [a for a in sys.argv[1:] if a != "--no-cache"]
    no_cache = "--no-cache" in sys.argv[1:]
    if not args:
        print(json.dumps({"ok": False, "error": "usage"}))
        return
    layer = args[0]
    if layer not in LAYERS and layer not in ("weather", "flights", "enrich"):
        print(json.dumps({"ok": False, "error": "unknown layer"}))
        return

    if layer == "weather" and len(args) >= 3:
        key = "weather-%.2f,%.2f" % (float(args[1]), float(args[2]))
    elif layer == "flights" and len(args) >= 3:
        key = "flights-%.1f,%.1f" % (float(args[1]), float(args[2]))
    elif layer == "enrich" and len(args) >= 3:
        q = args[3] if len(args) > 3 else ""
        qh = hashlib.md5(q.encode("utf-8")).hexdigest()[:8] if q else "0"
        key = "enrich-%.3f,%.3f-%s" % (float(args[1]), float(args[2]), qh)
    else:
        key = layer

    path = os.path.join(CACHE, key.replace("/", "_") + ".json")
    ttl = TTL.get(layer, 300)
    if not no_cache:
        try:
            if time.time() - os.path.getmtime(path) < ttl:
                with open(path) as fh:
                    sys.stdout.write(fh.read())
                return
        except OSError:
            pass
    try:
        if layer == "weather":
            items, extra = weather(args[1], args[2])
        elif layer == "flights":
            items, extra = flights(args[1], args[2], args[3] if len(args) > 3 else 250)
        elif layer == "enrich":
            items, extra = enrich(args[1], args[2], args[3] if len(args) > 3 else "", args[4] if len(args) > 4 else "")
        else:
            items, extra = LAYERS[layer]()
        payload = {"layer": layer, "ok": True, "fetched": int(time.time() * 1000), "items": items}
        payload.update(extra)
        res = json.dumps(payload)
        os.makedirs(CACHE, exist_ok=True)
        incoming = len(res.encode("utf-8"))
        cache_control.prepare_write(incoming, replace=path)
        tmp = path + ".tmp"
        try:
            with open(tmp, "w") as fh:
                fh.write(res)
            os.replace(tmp, path)
        finally:
            cache_control.release_write(incoming)
        print(res)
    except Exception as e:
        print(json.dumps({"layer": layer, "ok": False, "error": clean_str(e, 200), "items": []}))


if __name__ == "__main__":
    main()
