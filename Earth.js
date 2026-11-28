.pragma library
// Geometry, 3D orbital camera, astronomy, geodesy, and formatting helpers
// shared by the OmaEarth QML. Camera math must stay in step with
// shaders/globe.frag and shaders/stars.frag.

var D = Math.PI / 180
var EARTH_KM = 6371

function clamp(v, lo, hi) { return Math.max(lo, Math.min(hi, v)) }

function wrapLon(lon) {
  return ((((lon + 180) % 360) + 360) % 360) - 180
}

function wrapAngle180(deg) {
  return ((((deg + 180) % 360) + 360) % 360) - 180
}

function unit(lon, lat) {
  var l = lon * D, p = lat * D
  return [Math.cos(p) * Math.cos(l), Math.cos(p) * Math.sin(l), Math.sin(p)]
}

function dot(a, b) { return a[0] * b[0] + a[1] * b[1] + a[2] * b[2] }

function norm3(v) {
  var l = Math.hypot(v[0], v[1], v[2]) || 1
  return [v[0] / l, v[1] / l, v[2] / l]
}

// East / north / up at a point on the sphere, in world space (z = north pole).
function basis(lon, lat) {
  var l = lon * D, p = lat * D
  return {
    e: [-Math.sin(l), Math.cos(l), 0],
    n: [-Math.sin(p) * Math.cos(l), -Math.sin(p) * Math.sin(l), Math.cos(p)],
    u: [Math.cos(p) * Math.cos(l), Math.cos(p) * Math.sin(l), Math.sin(p)]
  }
}

// 3D orbital camera anchored above (lon, lat) at `altitudeKm`, rotated by
// `headingDeg` (0 = north-up) and tilted `pitchDeg` (0 = nadir straight-down).
function cameraFor(lon, lat, altitudeKm, headingDeg, pitchDeg, tanHalfFov, w, h) {
  var b = basis(lon, lat)
  var e = b.e, n = b.n, u = b.u
  var hd = (headingDeg || 0) * D
  var pt = clamp(pitchDeg || 0, 0, 72) * D
  var ch = Math.cos(hd), sh = Math.sin(hd)
  var cp = Math.cos(pt), sp = Math.sin(pt)
  var right = [ch * e[0] - sh * n[0], ch * e[1] - sh * n[1], ch * e[2] - sh * n[2]]
  var northH = [sh * e[0] + ch * n[0], sh * e[1] + ch * n[1], sh * e[2] + ch * n[2]]
  var back = [-sp * northH[0] + cp * u[0], -sp * northH[1] + cp * u[1], -sp * northH[2] + cp * u[2]]
  var rng = Math.max(0.00015, altitudeKm / EARTH_KM)
  var pos = [u[0] + rng * back[0], u[1] + rng * back[1], u[2] + rng * back[2]]
  var up = [cp * northH[0] + sp * u[0], cp * northH[1] + sp * u[1], cp * northH[2] + sp * u[2]]
  var fwd = [-back[0], -back[1], -back[2]]
  var dist = Math.hypot(pos[0], pos[1], pos[2])
  return {
    pos: pos, right: right, up: up, fwd: fwd, basis: b,
    dist: dist, range: rng, heading: headingDeg || 0, pitch: pitchDeg || 0,
    w: w, h: h, k: tanHalfFov / Math.max(1, h / 2)
  }
}

// Screen position of (lon, lat), or null when behind the horizon or camera.
function project(cam, lon, lat) {
  var P = unit(lon, lat)
  var dPos = dot(P, cam.pos)
  if (dPos <= 1.0 + 1e-6) return null
  var vx = P[0] - cam.pos[0], vy = P[1] - cam.pos[1], vz = P[2] - cam.pos[2]
  var pz = vx * cam.fwd[0] + vy * cam.fwd[1] + vz * cam.fwd[2]
  if (pz <= 1e-5) return null
  var px = vx * cam.right[0] + vy * cam.right[1] + vz * cam.right[2]
  var py = vx * cam.up[0] + vy * cam.up[1] + vz * cam.up[2]
  var sx = (px / pz) / cam.k
  var sy = (py / pz) / cam.k
  return { x: cam.w / 2 + sx, y: cam.h / 2 - sy, facing: dPos / cam.dist }
}

// Geographic point under a screen position, or null off the disc.
function unproject(cam, x, y) {
  var px = (x - cam.w / 2) * cam.k
  var py = -(y - cam.h / 2) * cam.k
  var rx = px * cam.right[0] + py * cam.up[0] + cam.fwd[0]
  var ry = px * cam.right[1] + py * cam.up[1] + cam.fwd[1]
  var rz = px * cam.right[2] + py * cam.up[2] + cam.fwd[2]
  var len = Math.hypot(rx, ry, rz) || 1
  rx /= len; ry /= len; rz /= len
  var b = cam.pos[0] * rx + cam.pos[1] * ry + cam.pos[2] * rz
  if (b >= 0) return null
  var c = dot(cam.pos, cam.pos) - 1.0
  var disc = b * b - c
  if (disc < 0) return null
  var t = -b - Math.sqrt(disc)
  if (t <= 0) return null
  var hx = cam.pos[0] + rx * t
  var hy = cam.pos[1] + ry * t
  var hz = cam.pos[2] + rz * t
  return { lon: Math.atan2(hy, hx) / D, lat: Math.asin(clamp(hz, -1, 1)) / D }
}

function angularDistance(lon1, lat1, lon2, lat2) {
  var a = unit(lon1, lat1), b = unit(lon2, lat2)
  return Math.acos(clamp(dot(a, b), -1, 1)) / D
}

// Initial great-circle bearing in degrees clockwise from true north [0, 360).
function bearingDeg(lon1, lat1, lon2, lat2) {
  var p1 = lat1 * D, p2 = lat2 * D, dl = (lon2 - lon1) * D
  var y = Math.sin(dl) * Math.cos(p2)
  var x = Math.cos(p1) * Math.sin(p2) - Math.sin(p1) * Math.cos(p2) * Math.cos(dl)
  return ((Math.atan2(y, x) / D) % 360 + 360) % 360
}

function compass16(deg) {
  var dirs = ["N", "NNE", "NE", "ENE", "E", "ESE", "SE", "SSE", "S", "SSW", "SW", "WSW", "W", "WNW", "NW", "NNW"]
  return dirs[Math.round((((deg % 360) + 360) % 360) / 22.5) % 16]
}

// Spherical interpolation between two (lon, lat) points.
function slerp(lon1, lat1, lon2, lat2, t) {
  var a = unit(lon1, lat1), b = unit(lon2, lat2)
  var c = clamp(dot(a, b), -1, 1)
  var om = Math.acos(c)
  if (om < 1e-6) return { lon: lon2, lat: lat2 }
  var s = Math.sin(om)
  var f1 = Math.sin((1 - t) * om) / s, f2 = Math.sin(t * om) / s
  var x = a[0] * f1 + b[0] * f2, y = a[1] * f1 + b[1] * f2, z = a[2] * f1 + b[2] * f2
  return { lon: Math.atan2(y, x) / D, lat: Math.asin(clamp(z / Math.hypot(x, y, z), -1, 1)) / D }
}

// Map-style zoom level: 0 is a 40,000 km wide view. 1.7 is the whole planet.
function zoomFor(altitudeKm, tanHalfFov) {
  return Math.log(40075 / Math.max(0.2, 2 * altitudeKm * tanHalfFov)) / Math.LN2
}

// Altitude that fits a cap of `radiusDeg` around the view centre.
function altitudeToFrame(radiusDeg, tanHalfFov, minAlt, maxAlt) {
  var r = clamp(radiusDeg, 0.005, 85) * D
  var fit = Math.atan(tanHalfFov) * 0.78
  var dist = Math.cos(r) + Math.sin(r) / Math.tan(fit)
  return clamp((dist - 1) * EARTH_KM, minAlt, maxAlt)
}

// Angular radius of what is on screen (edges/corners of viewport, or horizon).
function viewCap(cam) {
  var horizon = Math.acos(1 / Math.max(1.0001, cam.dist)) / D
  var c = unproject(cam, cam.w / 2, cam.h / 2)
  if (!c) return horizon
  var pts = [
    [0, 0], [cam.w, 0], [0, cam.h], [cam.w, cam.h],
    [cam.w / 2, 0], [cam.w / 2, cam.h], [0, cam.h / 2], [cam.w, cam.h / 2]
  ]
  var maxD = 0
  for (var i = 0; i < pts.length; i++) {
    var u = unproject(cam, pts[i][0], pts[i][1])
    if (!u) return horizon
    maxD = Math.max(maxD, angularDistance(c.lon, c.lat, u.lon, u.lat))
  }
  return Math.min(horizon, maxD)
}

// Dynamic map scale bar at screen centre: returns { label, px } or null.
function scaleBarSpec(cam) {
  var c = unproject(cam, cam.w / 2, cam.h / 2)
  var p2 = unproject(cam, cam.w / 2 + 80, cam.h / 2)
  if (!c || !p2) return null
  var kmPerPx = distanceKm(c.lon, c.lat, p2.lon, p2.lat) / 80
  if (!isFinite(kmPerPx) || kmPerPx <= 0) return null
  var targetKm = kmPerPx * 95
  var exp = Math.floor(Math.log(targetKm) / Math.LN10)
  var mag = Math.pow(10, exp)
  var nice = [1, 2, 5, 10]
  var chosen = mag
  for (var i = 0; i < nice.length; i++) {
    var cand = nice[i] * mag
    if (cand / kmPerPx >= 52 && cand / kmPerPx <= 135) { chosen = cand; break }
    if (cand / kmPerPx <= 135) chosen = cand
  }
  var px = clamp(chosen / kmPerPx, 45, 140)
  var lbl = chosen >= 1 ? (group(chosen) + " km") : (Math.round(chosen * 1000) + " m")
  return { label: lbl, px: Math.round(px) }
}

// Spherical polygon area in km^2 using Girard/L'Huilier excess over triangles.
function polygonAreaKm2(pts) {
  if (!pts || pts.length < 3) return 0
  var n = pts.length
  var sum = 0
  for (var i = 0; i < n; i++) {
    var a = pts[i], b = pts[(i + 1) % n]
    var lon1 = a.lon * D, lat1 = a.lat * D
    var lon2 = b.lon * D, lat2 = b.lat * D
    sum += wrapAngleRad(lon2 - lon1) * (2 + Math.sin(lat1) + Math.sin(lat2))
  }
  return Math.abs(sum * 0.5) * EARTH_KM * EARTH_KM
}

function wrapAngleRad(r) {
  var twoPi = Math.PI * 2
  return ((((r + Math.PI) % twoPi) + twoPi) % twoPi) - Math.PI
}

function antipode(lon, lat) {
  return { lon: wrapLon(lon + 180), lat: -lat }
}

// Small circle on the sphere around (lon, lat) with geodesic radius `radiusKm`.
function circleRing(lon, lat, radiusKm, steps) {
  steps = steps || 72
  var ang = clamp(radiusKm / EARTH_KM, 0.001, Math.PI - 0.01)
  var p0 = lat * D, l0 = lon * D
  var sa = Math.sin(ang), ca = Math.cos(ang)
  var sp0 = Math.sin(p0), cp0 = Math.cos(p0)
  var out = []
  for (var i = 0; i <= steps; i++) {
    var brg = (i / steps) * Math.PI * 2
    var p = Math.asin(clamp(sp0 * ca + cp0 * sa * Math.cos(brg), -1, 1))
    var l = l0 + Math.atan2(Math.sin(brg) * sa * cp0, ca - sp0 * Math.sin(p))
    out.push({ lon: wrapLon(l / D), lat: p / D })
  }
  return out
}

// ---- astronomy --------------------------------------------------------------
function gmstDeg(utcMs) {
  var jd = utcMs / 86400000.0 + 2440587.5
  var n = jd - 2451545.0
  return ((18.697374558 + 24.06570982441908 * n) % 24 + 24) % 24 * 15
}

function gmstRad(utcMs) { return gmstDeg(utcMs) * D }

function subsolar(utcMs) {
  var jd = utcMs / 86400000.0 + 2440587.5
  var n = jd - 2451545.0
  var L = ((280.460 + 0.9856474 * n) % 360 + 360) % 360
  var g = (((357.528 + 0.9856003 * n) % 360 + 360) % 360) * D
  var lam = (L + 1.915 * Math.sin(g) + 0.020 * Math.sin(2 * g)) * D
  var eps = (23.439 - 0.0000004 * n) * D
  var decl = Math.asin(Math.sin(eps) * Math.sin(lam))
  var ra = Math.atan2(Math.cos(eps) * Math.sin(lam), Math.cos(lam))
  return { lon: wrapLon(ra / D - gmstDeg(utcMs)), lat: decl / D, eclLon: lam }
}

function sublunar(utcMs) {
  var jd = utcMs / 86400000.0 + 2440587.5
  var n = jd - 2451545.0
  var L = (218.316 + 13.176396 * n) * D
  var M = (134.963 + 13.064993 * n) * D
  var F = (93.272 + 13.229350 * n) * D
  var lam = L + 6.289 * D * Math.sin(M)
  var bet = 5.128 * D * Math.sin(F)
  var eps = (23.439 - 0.0000004 * n) * D
  var decl = Math.asin(clamp(Math.sin(bet) * Math.cos(eps) + Math.cos(bet) * Math.sin(eps) * Math.sin(lam), -1, 1))
  var ra = Math.atan2(Math.sin(lam) * Math.cos(eps) - Math.tan(bet) * Math.sin(eps), Math.cos(lam))
  return { lon: wrapLon(ra / D - gmstDeg(utcMs)), lat: decl / D, eclLon: lam }
}

function moonPhase(utcMs) {
  var s = subsolar(utcMs)
  var m = sublunar(utcMs)
  var twoPi = Math.PI * 2
  var age = ((m.eclLon - s.eclLon) % twoPi + twoPi) % twoPi
  var frac = (1 - Math.cos(age)) * 0.5
  var oct = Math.floor(((age / twoPi) * 8 + 0.5) % 8)
  var names = ["New Moon", "Waxing Crescent", "First Quarter", "Waxing Gibbous",
               "Full Moon", "Waning Gibbous", "Last Quarter", "Waning Crescent"]
  var glyphs = ["🌑", "🌒", "🌓", "🌔", "🌕", "🌖", "🌗", "🌘"]
  return { phase: age / twoPi, illumination: frac, name: names[oct], glyph: glyphs[oct] }
}

// ---- formatting & safety ----------------------------------------------------
function group(n) {
  var s = String(Math.round(Math.abs(n)))
  var out = ""
  while (s.length > 3) { out = "," + s.slice(-3) + out; s = s.slice(0, -3) }
  return (n < 0 ? "-" : "") + s + out
}

function compact(n) {
  if (!n) return "—"
  var a = Math.abs(n)
  if (a >= 1e9) return (n / 1e9).toFixed(a >= 1e10 ? 1 : 2) + " B"
  if (a >= 1e6) return (n / 1e6).toFixed(a >= 1e7 ? 1 : 2) + " M"
  if (a >= 1e4) return (n / 1e3).toFixed(0) + " K"
  return group(n)
}

function compactUsdMillions(m) {
  if (!m || m <= 0) return ""
  if (m >= 1e6) return "$" + (m / 1e6).toFixed(2) + " T"
  if (m >= 1e3) return "$" + (m / 1e3).toFixed(1) + " B"
  return "$" + group(m) + " M"
}

function coord(lat, lon, digits) {
  digits = digits === undefined ? 4 : digits
  var wlon = wrapLon(lon)
  return Math.abs(lat).toFixed(digits) + "° " + (lat >= 0 ? "N" : "S") + "  " +
         Math.abs(wlon).toFixed(digits) + "° " + (wlon >= 0 ? "E" : "W")
}

function decimal(lat, lon) {
  return lat.toFixed(5) + ", " + wrapLon(lon).toFixed(5)
}

function altitude(km) {
  if (km >= 10000) return group(Math.round(km / 100) * 100) + " km"
  if (km >= 100) return group(Math.round(km)) + " km"
  return km.toFixed(1) + " km"
}

function flag(iso2) {
  var s = String(iso2 || "").toUpperCase()
  if (!/^[A-Z]{2}$/.test(s)) return ""
  return String.fromCodePoint(0x1F1E6 + s.charCodeAt(0) - 65, 0x1F1E6 + s.charCodeAt(1) - 65)
}

function googleEarthUrl(lat, lon, altitudeKm) {
  var range = Math.round(clamp(altitudeKm, 0.5, 30000) * 1000)
  return "https://earth.google.com/web/@" + lat.toFixed(6) + "," + wrapLon(lon).toFixed(6) +
         ",0a," + range + "d,35y,0h,0t,0r"
}

function googleMapsUrl(lat, lon, zoom) {
  return "https://www.google.com/maps/@" + lat.toFixed(6) + "," + wrapLon(lon).toFixed(6) + "," +
         Math.round(clamp(zoom, 2, 18)) + "z"
}

function osmUrl(lat, lon, zoom) {
  return "https://www.openstreetmap.org/#map=" + Math.round(clamp(zoom, 2, 18)) + "/" +
         lat.toFixed(5) + "/" + wrapLon(lon).toFixed(5)
}

function wikipediaUrl(name, wd) {
  if (wd && /^Q\d+$/.test(String(wd))) return "https://www.wikidata.org/wiki/Special:GoToLinkedPage/enwiki/" + wd
  return "https://en.wikipedia.org/wiki/Special:Search?search=" + encodeURIComponent(String(name || ""))
}

function sanitizeText(s, maxLen) {
  maxLen = maxLen || 240
  var t = String(s === undefined || s === null ? "" : s)
  t = t.replace(/[\u0000-\u001F\u007F]/g, " ")
  t = t.replace(/<[^>]*>/g, "")
  t = t.replace(/</g, "‹").replace(/>/g, "›").replace(/\s+/g, " ").trim()
  if (t.length > maxLen) t = t.slice(0, maxLen - 1) + "…"
  return t
}

function isSafeHttpUrl(u) {
  var s = String(u || "").trim()
  return /^https?:\/\/[^\s<>"{}|\\^`\[\]]+$/i.test(s)
}

// Mix two Qt colors; t = 0 is a.
function mix(a, b, t) {
  return Qt.rgba(a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t, 1)
}

// ---- weather (WMO codes) ----------------------------------------------------
function weatherKind(code, night) {
  var c = parseInt(String(code == null ? -1 : code), 10)
  if (isNaN(c) || c < 0 || c === 0) return night ? "moon" : "sun"
  if (c === 1 || c === 2) return night ? "cloud-moon" : "cloud-sun"
  if (c === 3) return "cloud"
  if (c === 45 || c === 48) return "fog"
  if (c === 71 || c === 73 || c === 75 || c === 77 || c === 85 || c === 86) return "snow"
  if (c === 95 || c === 96 || c === 99) return "storm"
  if (c >= 51) return "rain"
  return "cloud"
}

function weatherText(code) {
  var c = parseInt(String(code), 10)
  var m = { 0: "Clear", 1: "Mainly clear", 2: "Partly cloudy", 3: "Overcast", 45: "Fog", 48: "Rime fog",
            51: "Light drizzle", 53: "Drizzle", 55: "Heavy drizzle", 56: "Freezing drizzle", 57: "Freezing drizzle",
            61: "Light rain", 63: "Rain", 65: "Heavy rain", 66: "Freezing rain", 67: "Freezing rain",
            71: "Light snow", 73: "Snow", 75: "Heavy snow", 77: "Snow grains", 80: "Showers", 81: "Showers",
            82: "Violent showers", 85: "Snow showers", 86: "Snow showers", 95: "Thunderstorm",
            96: "Thunderstorm, hail", 99: "Thunderstorm, hail" }
  return m[c] || ""
}

function aqiLabel(aqi) {
  if (aqi === null || aqi === undefined || !isFinite(aqi)) return ""
  if (aqi <= 50) return "Good"
  if (aqi <= 100) return "Moderate"
  if (aqi <= 150) return "Sensitive"
  if (aqi <= 200) return "Unhealthy"
  if (aqi <= 300) return "Very unhealthy"
  return "Hazardous"
}

// ---- distance ---------------------------------------------------------------
function distanceKm(lon1, lat1, lon2, lat2) {
  return angularDistance(lon1, lat1, lon2, lat2) * D * EARTH_KM
}

function flightTime(km) {
  if (km < 150) return ""
  var mins = Math.round(30 + km / 850 * 60)
  var h = Math.floor(mins / 60), m = mins % 60
  return (h ? h + " h " : "") + (m < 10 && h ? "0" : "") + m + " min"
}

function relTime(ms) {
  if (!ms) return ""
  var s = Math.max(0, (Date.now() - ms) / 1000)
  if (s < 90) return "just now"
  if (s < 5400) return Math.round(s / 60) + " min ago"
  if (s < 129600) return Math.round(s / 3600) + " h ago"
  return Math.round(s / 86400) + " days ago"
}

function utcStamp(ms) {
  if (!ms) return ""
  var d = new Date(ms)
  function p(n) { return (n < 10 ? "0" : "") + n }
  return d.getUTCFullYear() + "-" + p(d.getUTCMonth() + 1) + "-" + p(d.getUTCDate()) + " " +
         p(d.getUTCHours()) + ":" + p(d.getUTCMinutes()) + " UTC"
}
