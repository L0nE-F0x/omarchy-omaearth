// OmaEarth gazetteer: search, coordinate parsing, fuzzy matching, reverse
// geocoding and label culling over data/places.json.
//
// Pure functions with no QML dependencies, so the same module runs inside the
// WorkerScript and under node for testing:
//   node tools/try-search.mjs "paris texas"

export const COUNTRY = 0, ADMIN1 = 1, CITY = 2, CAPITAL = 3, OCEAN = 4, SEA = 5,
  LAKE = 6, RIVER = 7, PEAK = 8, REGION = 9, ISLAND = 10, POINT = 11, AIRPORT = 12, PORT = 13

const D = Math.PI / 180
const EARTH_KM = 6371
const CELL = 4
const GW = 360 / CELL
const GH = 180 / CELL

const FOLD_MAP = { "ß": "ss", "ø": "o", "æ": "ae", "œ": "oe", "ł": "l", "đ": "d", "ı": "i", "þ": "th", "ð": "d" }

// Must match fold() in bake_places.py: aliases are stored pre-folded.
export function fold(s) {
  let t = String(s || "").toLowerCase().replace(/[ßøæœłđıþð]/g, c => FOLD_MAP[c])
  if (typeof t.normalize === "function") t = t.normalize("NFKD").replace(/[\u0300-\u036f]/g, "")
  t = t.replace(/['ʻʼ’`]/g, "")
  return t.replace(/[^a-z0-9]+/g, " ").trim()
}

const ABBREV = { mt: "mount", st: "saint", ft: "fort", pt: "point", is: "island", isl: "island", lk: "lake" }
function expandAbbrev(q) {
  const toks = q.split(" ")
  let changed = false
  for (let i = 0; i < toks.length; i++) {
    if (ABBREV[toks[i]]) { toks[i] = ABBREV[toks[i]]; changed = true }
  }
  return changed ? toks.join(" ") : ""
}

// Parse decimal or DMS coordinates from user input:
//   "-8.65, 115.21", "35.68 139.76", "35°41'22\"N 139°41'30\"E", "8.65S, 115.21E"
export function parseCoordinates(raw) {
  const s = String(raw || "").trim()
  if (!s || s.length > 64) return null
  // DMS: 35°41'22"N 139°41'30"E (or spaces instead of symbols)
  const dmsRe = /^([+-]?\d{1,3})\s*[°\s]\s*(\d{1,2})?\s*[′'\s]?\s*(\d{1,2}(?:\.\d+)?)?\s*[″"]?\s*([NSns])\s*[,;\s]+\s*([+-]?\d{1,3})\s*[°\s]\s*(\d{1,2})?\s*[′'\s]?\s*(\d{1,2}(?:\.\d+)?)?\s*[″"]?\s*([EWew])$/
  const dm = s.match(dmsRe)
  if (dm) {
    let lat = Number(dm[1]) + (Number(dm[2] || 0) / 60) + (Number(dm[3] || 0) / 3600)
    let lon = Number(dm[5]) + (Number(dm[6] || 0) / 60) + (Number(dm[7] || 0) / 3600)
    if (dm[4].toUpperCase() === "S") lat = -Math.abs(lat)
    if (dm[8].toUpperCase() === "W") lon = -Math.abs(lon)
    if (Math.abs(lat) <= 90 && Math.abs(lon) <= 180) return { lat, lon }
  }
  // Decimal with optional N/S/E/W suffixes
  const decRe = /^([+-]?\d{1,3}(?:\.\d+)?)\s*°?\s*([NSns])?\s*[,;\s]+\s*([+-]?\d{1,3}(?:\.\d+)?)\s*°?\s*([EWew])?$/
  const dc = s.match(decRe)
  if (dc) {
    let lat = Number(dc[1])
    let lon = Number(dc[3])
    if (dc[2]) lat = dc[2].toUpperCase() === "S" ? -Math.abs(lat) : Math.abs(lat)
    if (dc[4]) lon = dc[4].toUpperCase() === "W" ? -Math.abs(lon) : Math.abs(lon)
    if (isFinite(lat) && isFinite(lon) && Math.abs(lat) <= 90 && Math.abs(lon) <= 180) {
      return { lat, lon }
    }
  }
  return null
}

export function buildIndex(data) {
  const P = data.places
  const n = P.n.length
  const keys = new Array(n)
  const aliases = new Array(n)
  const dedupKeys = new Array(n)
  const countryPlaceIdx = new Array(data.countries.length).fill(-1)

  for (let i = 0; i < n; i++) {
    keys[i] = fold(P.n[i])
    aliases[i] = P.a[i] ? "|" + P.a[i] + "|" : ""
    dedupKeys[i] = String(P.n[i]).toLowerCase().split(/[ ,(-]/)[0]
    if (P.k[i] === COUNTRY && P.c[i] >= 0) countryPlaceIdx[P.c[i]] = i
  }

  // Spatial grid for label culling & fast reverse geocoding.
  const grid = new Array(GW * GH)
  for (let c = 0; c < grid.length; c++) grid[c] = []
  for (let i = 0; i < n; i++) {
    const cx = ((Math.floor((P.x[i] + 180) / CELL) % GW) + GW) % GW
    const cy = Math.min(GH - 1, Math.max(0, Math.floor((90 - P.y[i]) / CELL)))
    grid[cy * GW + cx].push(i)
  }
  for (let c = 0; c < grid.length; c++) {
    grid[c].sort((a, b) => (P.m[a] - P.m[b]) || (P.r[b] - P.r[a]))
  }

  // Token-prefix buckets: every word of every name and alias, by 1-, 2-, and 3-char prefix.
  const pre = {}
  function addTok(t, i) {
    if (!t) return
    const k1 = t.slice(0, 1)
    let b1 = pre[k1]
    if (!b1) b1 = pre[k1] = []
    if (b1[b1.length - 1] !== i) b1.push(i)
    if (t.length >= 2) {
      const k2 = t.slice(0, 2)
      let b2 = pre[k2]
      if (!b2) b2 = pre[k2] = []
      if (b2[b2.length - 1] !== i) b2.push(i)
    }
    if (t.length >= 3) {
      const k3 = t.slice(0, 3)
      let b3 = pre[k3]
      if (!b3) b3 = pre[k3] = []
      if (b3[b3.length - 1] !== i) b3.push(i)
    }
  }
  for (let i = 0; i < n; i++) {
    for (const t of keys[i].split(" ")) addTok(t, i)
    if (P.a[i]) for (const t of String(P.a[i]).split(/[| ]/)) addTok(t, i)
  }

  const countryKeys = data.countries.map(c => fold([c.name, c.long, c.iso2, c.iso3, c.continent].join(" ")))
  // Precompute context keys once so multi-token queries never call fold() at query time.
  const ctxKeys = new Array(n)
  for (let i = 0; i < n; i++) {
    const sub = P.s[i] >= 0 ? fold(data.subs[P.s[i]]) : ""
    const ck = P.c[i] >= 0 ? countryKeys[P.c[i]] : ""
    ctxKeys[i] = " " + (sub ? (ck ? sub + " " + ck : sub) : ck) + " "
  }

  // Metadata lookup for countries (currency codes, calling codes, TLDs, ISO codes).
  const metaBuckets = {}
  function addMeta(tok, placeIdx) {
    if (!tok || placeIdx < 0) return
    if (!metaBuckets[tok]) metaBuckets[tok] = []
    if (metaBuckets[tok].indexOf(placeIdx) < 0) metaBuckets[tok].push(placeIdx)
  }
  for (let ci = 0; ci < data.countries.length; ci++) {
    const c = data.countries[ci]
    const pi = countryPlaceIdx[ci]
    if (pi < 0) continue
    if (c.iso2) addMeta(fold(c.iso2), pi)
    if (c.iso3) addMeta(fold(c.iso3), pi)
    if (c.currency) addMeta(fold(c.currency), pi)
    if (c.currencyName) for (const w of fold(c.currencyName).split(" ")) if (w.length >= 3) addMeta(w, pi)
    if (c.tld) addMeta(fold(c.tld), pi)
    if (c.phone) addMeta("+" + String(c.phone).replace(/^\+/, ""), pi)
  }

  return {
    data, P, n, keys, aliases, dedupKeys, grid, pre,
    countryKeys, ctxKeys, countryPlaceIdx, metaBuckets,
    subs: data.subs, frames: data.frames || {}
  }
}

const EXACT_BONUS = {
  [COUNTRY]: 150, [ADMIN1]: 120, [ISLAND]: 130, [REGION]: 100,
  [OCEAN]: 150, [SEA]: 100, [LAKE]: 80, [RIVER]: 60, [PEAK]: 80, [POINT]: 40,
  [AIRPORT]: 90, [PORT]: 70
}

function nameScore(key, q) {
  if (key === q) return 4
  if (key.startsWith(q)) return 3
  if (key.indexOf(" " + q) >= 0) return 2
  if (q.length >= 3 && key.indexOf(q) >= 0) return 1
  return 0
}

function aliasScore(padded, q) {
  if (!padded) return 0
  if (padded.indexOf("|" + q + "|") >= 0) return 3.5
  if (padded.indexOf("|" + q) >= 0) return 2.5
  if (padded.indexOf(" " + q) >= 0) return 1.5
  return 0
}

function matchScore(ix, i, q) {
  return Math.max(nameScore(ix.keys[i], q), aliasScore(ix.aliases[i], q))
}

// Bounded optimal string alignment (Damerau-Levenshtein) for typo recovery.
function damerauMax(a, b, maxDist) {
  const la = a.length, lb = b.length
  if (Math.abs(la - lb) > maxDist) return maxDist + 1
  const prev2 = new Array(lb + 1), prev = new Array(lb + 1), curr = new Array(lb + 1)
  for (let j = 0; j <= lb; j++) prev[j] = j
  for (let i = 1; i <= la; i++) {
    curr[0] = i
    let rowMin = i
    const ai = a.charCodeAt(i - 1)
    for (let j = 1; j <= lb; j++) {
      const cost = ai === b.charCodeAt(j - 1) ? 0 : 1
      let v = Math.min(prev[j] + 1, curr[j - 1] + 1, prev[j - 1] + cost)
      if (i > 1 && j > 1 && ai === b.charCodeAt(j - 2) && a.charCodeAt(i - 2) === b.charCodeAt(j - 1)) {
        v = Math.min(v, prev2[j - 2] + 1)
      }
      curr[j] = v
      if (v < rowMin) rowMin = v
    }
    if (rowMin > maxDist) return maxDist + 1
    for (let j = 0; j <= lb; j++) { prev2[j] = prev[j]; prev[j] = curr[j] }
  }
  return prev[lb]
}

export function subtitle(ix, i) {
  const P = ix.P
  const k = P.k[i]
  const sub = P.s[i] >= 0 ? ix.subs[P.s[i]] : ""
  const country = P.c[i] >= 0 ? ix.data.countries[P.c[i]].name : ""
  if (k === COUNTRY) return sub
  const bits = []
  if (k === CAPITAL) bits.push("Capital")
  if (sub) bits.push(sub)
  if (country && (k === CITY || k === CAPITAL || k === ADMIN1 || k === PEAK || k === LAKE || k === ISLAND || k === AIRPORT || k === PORT)) bits.push(country)
  return bits.join(" · ")
}

export function placeAt(ix, i) {
  const P = ix.P
  const f = ix.frames[String(i)]
  return {
    i, name: P.n[i], kind: P.k[i], sub: subtitle(ix, i),
    lon: P.x[i], lat: P.y[i], rank: P.r[i], pop: P.p[i], elev: P.e[i],
    country: P.c[i], tz: P.t[i] >= 0 ? ix.data.tz[P.t[i]] : "",
    radius: P.z[i] / 100,
    frame: f ? { lon: f[0], lat: f[1], radius: f[2] } : null,
  }
}

function degDistApprox(lon1, lat1, lon2, lat2) {
  const p1 = lat1 * D, p2 = lat2 * D
  const c = Math.sin(p1) * Math.sin(p2) + Math.cos(p1) * Math.cos(p2) * Math.cos((lon2 - lon1) * D)
  return Math.acos(Math.max(-1, Math.min(1, c))) / D
}

// Ranked search over coordinates, metadata, names, aliases, abbreviations,
// multi-token context, and bounded typo tolerance.
export function search(ix, query, limit, viewLon, viewLat) {
  limit = limit || 12
  const out = []

  // 1. Direct coordinate query
  const parsedCoord = parseCoordinates(query)
  if (parsedCoord) {
    const near = nearest(ix, parsedCoord.lon, parsedCoord.lat, 8, [CITY, CAPITAL, PEAK, ISLAND])
    const sub = near
      ? "Coordinates · near " + near.name + (near.country >= 0 ? ", " + ix.data.countries[near.country].name : "")
      : "Coordinates"
    out.push({
      i: -1, kind: POINT, coordHit: true,
      name: Math.abs(parsedCoord.lat).toFixed(4) + "° " + (parsedCoord.lat >= 0 ? "N" : "S") + ", " +
            Math.abs(parsedCoord.lon).toFixed(4) + "° " + (parsedCoord.lon >= 0 ? "E" : "W"),
      sub, lon: parsedCoord.lon, lat: parsedCoord.lat, rank: 999,
      pop: 0, elev: 0, country: near ? near.country : -1, tz: near ? near.tz : "",
      radius: 0.45, frame: null
    })
  }

  const rawTrim = String(query || "").trim()
  const q = fold(rawTrim)
  if (!q && !out.length) return out

  const hits = []
  const seen = {}
  const P = ix.P
  const r = P.r
  const k = P.k
  const hasView = isFinite(viewLon) && isFinite(viewLat)

  // 2. Country metadata lookup (+62, JPY, IDN, .uk, etc.)
  const rawMetaKey = rawTrim.startsWith("+") ? "+" + rawTrim.slice(1).replace(/\D/g, "") : q
  const metaList = ix.metaBuckets[rawMetaKey]
  if (metaList) {
    for (const pi of metaList) {
      seen[pi] = true
      hits.push({ i: pi, score: 3400 + r[pi] })
    }
  }

  // 3. Direct & abbreviation-expanded prefix lookup
  const queries = [q]
  const exp = expandAbbrev(q)
  if (exp && exp !== q) queries.push(exp)

  for (const qq of queries) {
    const tokens = qq.split(" ")
    const pkey = tokens[0].length >= 3 ? tokens[0].slice(0, 3) : tokens[0].slice(0, 2)
    const cand = ix.pre[pkey] || []
    for (let j = 0; j < cand.length; j++) {
      const i = cand[j]
      if (seen[i]) continue
      const s = matchScore(ix, i, qq)
      if (s <= 0) continue
      seen[i] = true
      const bonus = s >= 3.5 ? (EXACT_BONUS[k[i]] || 0) : 0
      const prox = hasView ? Math.round(35 * Math.exp(-degDistApprox(viewLon, viewLat, P.x[i], P.y[i]) / 18)) : 0
      hits.push({ i, score: s * 1000 + r[i] + bonus + prox })
    }

    // 4. Multi-token "place + context" split ("paris texas", "bali indonesia")
    if (tokens.length >= 2) {
      for (let cut = 1; cut < tokens.length; cut++) {
        const head = tokens.slice(0, cut).join(" ")
        const tail = tokens.slice(cut)
        for (let j = 0; j < cand.length; j++) {
          const i = cand[j]
          if (seen[i]) continue
          const s = matchScore(ix, i, head)
          if (s < 1.5) continue
          const ctx = ix.ctxKeys[i]
          let ok = true
          for (const t of tail) {
            if (ctx.indexOf(" " + t) < 0) { ok = false; break }
          }
          if (!ok) continue
          seen[i] = true
          hits.push({ i, score: (s - 0.6) * 1000 + r[i] })
        }
      }
    }
  }

  // 5. Mid-word substring fallback ("ndon" -> London)
  if (hits.length < Math.min(3, limit) && q.length >= 3) {
    for (let i = 0; i < ix.n; i++) {
      if (seen[i]) continue
      if (ix.keys[i].indexOf(q) >= 0) {
        seen[i] = true
        hits.push({ i, score: 1000 + r[i] })
      }
    }
  }

  // 6. Typo-tolerant Damerau-Levenshtein fallback ("rekyavik" -> Reykjavik)
  if (hits.length < 4 && q.length >= 4) {
    const maxDist = q.length >= 7 ? 2 : 1
    const bucket = ix.pre[q[0]] || []
    for (let j = 0; j < bucket.length; j++) {
      const i = bucket[j]
      if (seen[i]) continue
      const key = ix.keys[i]
      if (Math.abs(key.length - q.length) <= maxDist) {
        const d = damerauMax(q, key, maxDist)
        if (d <= maxDist) {
          seen[i] = true
          hits.push({ i, score: (2.2 - d * 0.6) * 1000 + r[i] })
        }
      }
    }
    if (hits.length < 2 && q.length >= 5) {
      for (let i = 0; i < ix.n; i++) {
        if (seen[i]) continue
        const key = ix.keys[i]
        if (Math.abs(key.length - q.length) <= 1 && r[i] >= 350) {
          const d = damerauMax(q, key, 1)
          if (d <= 1) {
            seen[i] = true
            hits.push({ i, score: 1600 + r[i] })
          }
        }
      }
    }
  }

  hits.sort((a, b) => b.score - a.score)
  for (let j = 0; j < hits.length && out.length < limit; j++) out.push(placeAt(ix, hits[j].i))
  return out
}

const MAX_ZOOM = { [OCEAN]: 5.8, [SEA]: 10.5, [COUNTRY]: 9.5, [REGION]: 10.0 }

// Places inside the visible cap whose label zoom has been reached.
export function labelsForView(ix, view) {
  const P = ix.P
  const zoom = view.zoom
  const zm = zoom * 10
  const cap = Math.min(view.cap, 179)
  const cosCap = Math.cos(cap * D)
  const lat0 = view.lat * D
  const sinLat0 = Math.sin(lat0), cosLat0 = Math.cos(lat0)
  const rowMin = Math.max(0, Math.floor((90 - Math.min(90, view.lat + cap)) / CELL))
  const rowMax = Math.min(GH - 1, Math.floor((90 - Math.max(-90, view.lat - cap)) / CELL))
  const found = []
  for (let row = rowMin; row <= rowMax; row++) {
    const latTop = 90 - row * CELL
    const latBot = latTop - CELL
    const edge = Math.min(Math.abs(latTop), Math.abs(latBot))
    const nearPole = (latTop >= 90 - 1e-9) || (latBot <= -90 + 1e-9)
    let cols
    const cosEdge = Math.cos(edge * D)
    const half = (nearPole || cap >= 89 || cosEdge < 1e-3) ? 180 : Math.min(180, cap / cosEdge + CELL)
    if (half >= 180) {
      cols = null
    } else {
      cols = []
      const c0 = Math.floor((view.lon - half + 180) / CELL)
      const c1 = Math.floor((view.lon + half + 180) / CELL)
      for (let c = c0; c <= c1; c++) cols.push(((c % GW) + GW) % GW)
    }
    const count = cols ? cols.length : GW
    for (let ci = 0; ci < count; ci++) {
      const col = cols ? cols[ci] : ci
      const list = ix.grid[row * GW + col]
      for (let j = 0; j < list.length; j++) {
        const i = list[j]
        if (P.m[i] > zm) break
        const k = P.k[i]
        if ((k === AIRPORT || k === PORT) && view.infra === false) continue
        if (MAX_ZOOM[k] !== undefined && zoom > MAX_ZOOM[k]) continue
        const la = P.y[i] * D
        const cosd = sinLat0 * Math.sin(la) + cosLat0 * Math.cos(la) * Math.cos((P.x[i] - view.lon) * D)
        if (cosd >= cosCap) found.push(i)
      }
    }
  }
  found.sort((a, b) => P.r[b] - P.r[a])
  const max = view.max || 400
  const out = []
  for (let j = 0; j < found.length && j < max; j++) {
    const i = found[j]
    out.push({ i, n: P.n[i], d: ix.dedupKeys[i], k: P.k[i], x: P.x[i], y: P.y[i], r: P.r[i], e: P.e[i] })
  }
  return out
}

// Closest labelled place to a point, for "what is here" on click.
export function nearest(ix, lon, lat, maxDeg, kinds) {
  const P = ix.P
  const cosMax = Math.cos(maxDeg * D)
  const la0 = lat * D
  const sin0 = Math.sin(la0), cos0 = Math.cos(la0)
  let best = -1, bestCos = cosMax
  for (let i = 0; i < ix.n; i++) {
    if (kinds && kinds.indexOf(P.k[i]) < 0) continue
    const la = P.y[i] * D
    const c = sin0 * Math.sin(la) + cos0 * Math.cos(la) * Math.cos((P.x[i] - lon) * D)
    if (c > bestCos) { bestCos = c; best = i }
  }
  return best >= 0 ? placeAt(ix, best) : null
}

// Rich reverse-geocoding for any click on land or ocean.
export function whatsHere(ix, lon, lat, zoom) {
  const P = ix.P
  const pointCap = Math.max(0.08, Math.min(5.0, 8.0 / Math.pow(2, Math.max(0, (zoom || 3) - 2))))
  const nearestPoint = nearest(ix, lon, lat, pointCap, [CITY, CAPITAL, PEAK, ISLAND, POINT, AIRPORT, PORT])
  const nearestCity = nearest(ix, lon, lat, 12.0, [CITY, CAPITAL])

  // Find enclosing marine/physical feature; smaller specific features beat vast oceans.
  const la0 = lat * D, sin0 = Math.sin(la0), cos0 = Math.cos(la0)
  let bestPoly = -1, bestScore = -1e9
  for (let i = 0; i < ix.n; i++) {
    const k = P.k[i]
    if (k !== LAKE && k !== SEA && k !== OCEAN && k !== ISLAND && k !== REGION) continue
    const rad = Math.max(0.6, (P.z[i] / 100) * 1.15)
    if (Math.abs(P.y[i] - lat) > rad * 1.25) continue
    const la = P.y[i] * D
    const c = sin0 * Math.sin(la) + cos0 * Math.cos(la) * Math.cos((P.x[i] - lon) * D)
    const dist = Math.acos(Math.max(-1, Math.min(1, c))) / D
    if (dist <= rad) {
      const base = k === LAKE ? (42 - rad * 0.6)
                 : (k === ISLAND && rad <= 8) ? (36 - rad * 0.8)
                 : k === SEA ? (28 - rad * 0.5)
                 : k === OCEAN ? (12 - rad * 0.1)
                 : (16 - rad * 0.8)
      const specificity = base - dist
      if (specificity > bestScore) { bestScore = specificity; bestPoly = i }
    }
  }
  const waterOrRegion = bestPoly >= 0 ? placeAt(ix, bestPoly) : null
  const cityDistKm = nearestCity ? Math.round(degDistApprox(lon, lat, nearestCity.lon, nearestCity.lat) * D * EARTH_KM) : 0
  return {
    nearestPlace: nearestPoint,
    waterOrRegion,
    nearestCity,
    cityDistKm,
  }
}

export function largestInTz(ix, tz) {
  const t = ix.data.tz.indexOf(tz)
  if (t < 0) return null
  const P = ix.P
  let best = -1
  for (let i = 0; i < ix.n; i++) {
    if (P.t[i] === t && (P.k[i] === CITY || P.k[i] === CAPITAL) && (best < 0 || P.p[i] > P.p[best])) best = i
  }
  return best >= 0 ? placeAt(ix, best) : null
}
