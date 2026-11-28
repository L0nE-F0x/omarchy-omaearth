#version 440
// OmaEarth globe: a ray-traced unit sphere seen from a 3D orbital camera.
//
// Everything is drawn from baked opaque RGB textures (tools/bake_rasters.py)
// and tinted with the active Omarchy theme. Supports arbitrary 3D tilt/heading,
// 8K SDF vector lines, cloud deck + shadows, political 7-color atlas mode,
// real-time day/night with ocean specular glint, hybrid night city lights,
// and geomagnetic aurora ovals.

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
  mat4 qt_Matrix;
  float qt_Opacity;
  vec2 viewSize;        // item size in logical px
  float tanHalfFov;     // vertical half field of view
  float dist;           // camera distance from Earth centre, in radii
  vec3 camPos;          // camera position in world space (earth radii)
  vec3 camRight;
  vec3 camUp;
  vec3 camFwd;
  vec3 sunDir;          // world-space direction to the sun
  float sunlight;       // 0 = studio light, 1 = real day/night
  float zoom;           // map-style zoom level (1.7 = whole planet)
  float dpr;            // device px per logical px
  vec4 spaceColor;
  vec4 oceanDeep;
  vec4 oceanShallow;
  vec4 landLow;
  vec4 landHigh;
  vec4 iceColor;
  vec4 lineColor;
  vec4 waterLine;
  vec4 accent;
  vec4 glowColor;
  float selId;          // country texture id, 0 = none
  float hoverId;
  float showBorders;
  float showGrid;
  float showRelief;
  float showClouds;
  float showPolitical;
  float auroraPower;    // 0 = off, 0.2..1.0 scaled by Kp
  float cloudDrift;     // longitudinal drift offset [0..1)
  float gridStep;       // degrees between graticule lines
  float intro;          // 0 -> 1 fade-in
  vec4 tileBounds;      // (u0, v0, spanU, spanV) in Mercator [0..1]
  float basemapStyle;   // 0=vector, 1=dark_base (Theme HD), 2=sat, 3=topo, 4=osm, 5=ocean
};

layout(binding = 1) uniform sampler2D vectorTex;
layout(binding = 2) uniform sampler2D terrainTex;
layout(binding = 3) uniform sampler2D identTex;
layout(binding = 4) uniform sampler2D cloudsTex;
layout(binding = 5) uniform sampler2D detailTex;

const float PI = 3.14159265358979;
const float COAST_RANGE = 10.0;   // bake_rasters.py
const float LINE_RANGE = 8.0;

float toPx(float d) {
  float g = length(vec2(dFdx(d), dFdy(d)));
  return d / max(g, 1e-6);
}

float lineAlpha(float dPx, float halfWidth) {
  return clamp(halfWidth + 0.5 - abs(dPx), 0.0, 1.0);
}

float lineFrom(vec4 c, vec2 f) {
  vec4 a = abs(c);
  float s = mix(mix(c.x, c.y, f.x), mix(c.z, c.w, f.x), f.y);
  float u = mix(mix(a.x, a.y, f.x), mix(a.z, a.w, f.x), f.y);
  float lo = min(min(c.x, c.y), min(c.z, c.w));
  float hi = max(max(c.x, c.y), max(c.z, c.w));
  float near = min(min(a.x, a.y), min(a.z, a.w));
  return (lo < 0.0 && hi > 0.0 && near < 0.8) ? abs(s) : u;
}

vec2 lineField2(sampler2D tex, vec2 uv, float rng) {
  ivec2 sz = textureSize(tex, 0);
  vec2 p = uv * vec2(sz) - 0.5;
  vec2 f = fract(p);
  ivec2 i0 = ivec2(floor(p));
  int x0 = (i0.x % sz.x + sz.x) % sz.x;
  int x1 = (x0 + 1) % sz.x;
  int y0 = clamp(i0.y, 0, sz.y - 1);
  int y1 = clamp(i0.y + 1, 0, sz.y - 1);
  vec3 t00 = texelFetch(tex, ivec2(x0, y0), 0).rgb;
  vec3 t10 = texelFetch(tex, ivec2(x1, y0), 0).rgb;
  vec3 t01 = texelFetch(tex, ivec2(x0, y1), 0).rgb;
  vec3 t11 = texelFetch(tex, ivec2(x1, y1), 0).rgb;
  vec4 g = (vec4(t00.g, t10.g, t01.g, t11.g) * 255.0 - 128.0) * (rng / 127.0);
  vec4 b = (vec4(t00.b, t10.b, t01.b, t11.b) * 255.0 - 128.0) * (rng / 127.0);
  return vec2(lineFrom(g, f), lineFrom(b, f));
}

float lineField(sampler2D tex, vec3 chan, vec2 uv, float rng) {
  ivec2 sz = textureSize(tex, 0);
  vec2 p = uv * vec2(sz) - 0.5;
  vec2 f = fract(p);
  ivec2 i0 = ivec2(floor(p));
  int x0 = (i0.x % sz.x + sz.x) % sz.x;
  int x1 = (x0 + 1) % sz.x;
  int y0 = clamp(i0.y, 0, sz.y - 1);
  int y1 = clamp(i0.y + 1, 0, sz.y - 1);
  vec4 c = vec4(dot(texelFetch(tex, ivec2(x0, y0), 0).rgb, chan),
                dot(texelFetch(tex, ivec2(x1, y0), 0).rgb, chan),
                dot(texelFetch(tex, ivec2(x0, y1), 0).rgb, chan),
                dot(texelFetch(tex, ivec2(x1, y1), 0).rgb, chan));
  c = (c * 255.0 - 128.0) * (rng / 127.0);
  return lineFrom(c, f);
}

float idWeight(vec2 uv, float target) {
  if (target < 0.5) return 0.0;
  vec2 size = vec2(textureSize(identTex, 0));
  vec2 p = uv * size - 0.5;
  vec2 f = fract(p);
  ivec2 i0 = ivec2(floor(p));
  ivec2 sz = ivec2(size);
  float acc = 0.0;
  for (int k = 0; k < 4; k++) {
    ivec2 o = ivec2(k & 1, k >> 1);
    ivec2 q = i0 + o;
    q.x = (q.x + sz.x) % sz.x;
    q.y = clamp(q.y, 0, sz.y - 1);
    float id = floor(texelFetch(identTex, q, 0).r * 255.0 + 0.5);
    float w = (o.x == 1 ? f.x : 1.0 - f.x) * (o.y == 1 ? f.y : 1.0 - f.y);
    acc += (abs(id - target) < 0.5 ? 1.0 : 0.0) * w;
  }
  return acc;
}

vec3 politicalTone(float mc) {
  if (mc < 1.5) return accent.rgb;
  if (mc < 2.5) return glowColor.rgb;
  if (mc < 3.5) return waterLine.rgb;
  if (mc < 4.5) return mix(accent.rgb, vec3(0.95, 0.72, 0.36), 0.45);
  if (mc < 5.5) return mix(glowColor.rgb, vec3(0.42, 0.85, 0.65), 0.45);
  if (mc < 6.5) return mix(accent.rgb, vec3(0.88, 0.46, 0.64), 0.45);
  return mix(waterLine.rgb, lineColor.rgb, 0.42);
}

void main() {
  vec2 p = (qt_TexCoord0 - 0.5) * viewSize;
  float k = tanHalfFov / max(1.0, viewSize.y * 0.5);
  vec3 rd = normalize(p.x * k * camRight - p.y * k * camUp + camFwd);

  // 3D ray/sphere intersection in world space.
  float b = dot(camPos, rd);
  float perp2 = max(0.0, dot(camPos, camPos) - b * b);
  float disc = 1.0 - perp2;
  float t = b < 0.0 ? (-b - sqrt(max(disc, 0.0))) : 0.0;
  vec3 hitPos = camPos + rd * t;
  vec3 n = normalize(hitPos);

  float perp = b < 0.0 ? (sqrt(perp2) - 1.0) : 1.0;
  float perpPx = perp / max(length(vec2(dFdx(perp), dFdy(perp))), 1e-7);
  float cover = b < 0.0 ? clamp(0.5 - perpPx, 0.0, 1.0) : 0.0;

  // Atmosphere halo outside the limb (stronger on the sunlit limb).
  float sunLimb = mix(1.0, 0.28 + 0.92 * smoothstep(-0.35, 0.45, dot(n, sunDir)), sunlight);
  float halo = exp(-max(perp, 0.0) / 0.036) * step(0.0, perp) * 0.56 * sunLimb;
  vec3 haloCol = mix(glowColor.rgb, mix(glowColor.rgb, accent.rgb, 0.25),
                     sunlight * exp(-abs(dot(n, sunDir)) / 0.14) * 0.35);
  vec4 space = vec4(haloCol * halo, halo);

  if (perp > 0.06) {
    fragColor = space * intro * qt_Opacity;
    return;
  }

  float lon = atan(n.y, n.x);
  float lat = asin(clamp(n.z, -1.0, 1.0));
  vec2 uv = vec2(lon / (2.0 * PI) + 0.5, 0.5 - lat / PI);

  vec2 dx = dFdx(uv);
  vec2 dy = dFdy(uv);
  dx.x -= floor(dx.x + 0.5);
  dy.x -= floor(dy.x + 0.5);

  vec3 V = textureGrad(vectorTex, uv, dx, dy).rgb;
  vec3 T = textureGrad(terrainTex, uv, dx, dy).rgb;
  vec3 I = textureGrad(identTex, uv, dx, dy).rgb;

  float coastT = (V.r * 255.0 - 128.0) * (COAST_RANGE / 127.0);
  float coastPx = toPx(coastT);

  float riverFade = smoothstep(2.4, 4.0, zoom);
  float adminFade = smoothstep(3.2, 4.8, zoom) * showBorders;
  float borderPx = 1e4, adminPx = 1e4, riverPx = 1e4;
  if (showBorders > 0.0) {
    vec2 ba = lineField2(vectorTex, uv, LINE_RANGE);
    borderPx = toPx(ba.x);
    if (adminFade > 0.0) adminPx = toPx(ba.y);
  }
  if (riverFade > 0.0) riverPx = toPx(lineField(terrainTex, vec3(0.0, 0.0, 1.0), uv, LINE_RANGE));

  // Graticule distances + Tropics / Polar circles.
  float lonDeg = degrees(lon);
  float latDeg = degrees(lat);
  float gLon = abs(fract(lonDeg / gridStep + 0.5) - 0.5) * gridStep;
  float gLat = abs(fract(latDeg / gridStep + 0.5) - 0.5) * gridStep;
  float dLonDx = dFdx(lonDeg); dLonDx -= 360.0 * floor(dLonDx / 360.0 + 0.5);
  float dLonDy = dFdy(lonDeg); dLonDy -= 360.0 * floor(dLonDy / 360.0 + 0.5);
  float dLatLen = max(length(vec2(dFdx(latDeg), dFdy(latDeg))), 1e-6);
  float gLonPx = gLon / max(length(vec2(dLonDx, dLonDy)), 1e-6);
  float gLatPx = gLat / dLatLen;
  float eqPx = abs(latDeg) / dLatLen;
  float tropicPx = min(abs(abs(latDeg) - 23.436), abs(abs(latDeg) - 66.564)) / dLatLen;

  // ------------------------------------------------------------ surface
  float land = clamp(coastPx + 0.5, 0.0, 1.0);
  float relief = (T.r - 0.5) * 2.0 * showRelief * mix(1.0, 0.45, smoothstep(5.8, 8.8, zoom));
  float elev = clamp((T.g * 255.0 - 128.0) / 127.0, 0.0, 1.0);
  float depth = clamp(T.g * 255.0 / 127.0, 0.0, 1.0);
  float shelf = textureGrad(cloudsTex, uv, dx, dy).b;

  vec3 sea = mix(oceanDeep.rgb, oceanShallow.rgb, clamp(pow(depth, 3.6) + shelf * 0.22, 0.0, 1.0));
  sea *= 1.0 + relief * 0.36;
  vec3 ground = mix(landLow.rgb, landHigh.rgb, pow(elev, 0.55));
  ground = mix(ground, iceColor.rgb, clamp(I.b, 0.0, 1.0) * 0.85);
  ground *= 1.0 + relief * 0.62;
  vec3 col = mix(sea, ground, land);

  // Political 7-color atlas mode.
  if (showPolitical > 0.001) {
    ivec2 csz = textureSize(cloudsTex, 0);
    int cx = (int(floor(uv.x * float(csz.x))) % csz.x + csz.x) % csz.x;
    int cy = clamp(int(floor(uv.y * float(csz.y))), 0, csz.y - 1);
    float mcRaw = texelFetch(cloudsTex, ivec2(cx, cy), 0).g * 255.0;
    float mc = floor(mcRaw / 32.0 + 0.5);
    if (mc > 0.5) {
      col = mix(col, politicalTone(mc), showPolitical * land * 0.24);
    }
  }

  // Country hover & selection tinting.
  float hov = idWeight(uv, hoverId) * land;
  float selRaw = idWeight(uv, selId);
  float sel = selRaw * land;
  col = mix(col, lineColor.rgb, hov * 0.07);
  col = mix(col, accent.rgb, sel * 0.18);

  // Sample dynamic high-detail Web Mercator tile pyramid (Theme HD / Sat / Topo / OSM / Ocean).
  float tileCov = 0.0;
  if (basemapStyle > 0.5 && tileBounds.z > 0.00001 && abs(latDeg) < 85.0) {
    float latClamped = clamp(lat, -1.4844222, 1.4844222);
    float sLat = sin(latClamped);
    float mercV = 0.5 - log((1.0 + sLat) / max(1e-6, 1.0 - sLat)) / (4.0 * PI);

    float du = mod(uv.x - tileBounds.x, 1.0);
    float dv = mercV - tileBounds.y;
    if (du >= 0.0 && du < tileBounds.z && dv >= 0.0 && dv < tileBounds.w) {
      vec2 patchUV = vec2(du / tileBounds.z, dv / tileBounds.w);
      vec4 tileSample = texture(detailTex, patchUV);
      if (tileSample.a > 0.02) {
        vec3 tc = tileSample.rgb / max(tileSample.a, 0.02);
        float edgeFade = smoothstep(0.0, 0.022, min(min(patchUV.x, 1.0 - patchUV.x), min(patchUV.y, 1.0 - patchUV.y)));
        tileCov = tileSample.a * edgeFade * smoothstep(2.0, 3.2, zoom + 0.4);
        vec3 styledTile = tc;
        float isHD = step(0.5, basemapStyle) * (1.0 - step(1.5, basemapStyle));
        if (isHD > 0.5) {
          // Esri World_Dark_Gray_Base luminance separates ocean (~0.138), land (~0.280), and roads/features.
          float lum = dot(tc, vec3(0.2126, 0.7152, 0.0722));
          float tileLand = smoothstep(0.165, 0.235, lum);
          float detailBump = clamp((lum - mix(0.138, 0.280, tileLand)) * 4.2, -0.45, 0.65);
          vec3 hdSea = mix(oceanDeep.rgb, oceanShallow.rgb, clamp(pow(depth, 3.6) + shelf * 0.22, 0.0, 1.0));
          hdSea *= 1.0 + relief * 0.25 + detailBump * 0.42;
          vec3 hdLand = mix(landLow.rgb, landHigh.rgb, clamp(pow(elev, 0.55) * 0.55 + detailBump * 0.35 + 0.22, 0.0, 1.0));
          hdLand = mix(hdLand, iceColor.rgb, clamp(I.b, 0.0, 1.0) * 0.76);
          hdLand *= 1.0 + relief * 0.42 + detailBump * 0.36;
          float lumGrad = max(length(vec2(dFdx(lum), dFdy(lum))), 1e-4);
          float tileCoastPx = (lum - 0.205) / lumGrad;
          styledTile = mix(hdSea, hdLand, tileLand);
          // Crisp urban street & transit structure from darker micro-lines on land.
          float roadHint = smoothstep(0.24, 0.14, lum) * tileLand * smoothstep(3.2, 8.0, zoom);
          styledTile = mix(styledTile, mix(landLow.rgb, lineColor.rgb, 0.24), roadHint * 0.68);
          if (showPolitical > 0.001) {
            ivec2 csz = textureSize(cloudsTex, 0);
            int cx = (int(floor(uv.x * float(csz.x))) % csz.x + csz.x) % csz.x;
            int cy = clamp(int(floor(uv.y * float(csz.y))), 0, csz.y - 1);
            float mcRaw = texelFetch(cloudsTex, ivec2(cx, cy), 0).g * 255.0;
            float mc = floor(mcRaw / 32.0 + 0.5);
            if (mc > 0.5) styledTile = mix(styledTile, politicalTone(mc), showPolitical * tileLand * 0.22);
          }
          styledTile = mix(styledTile, lineColor.rgb, hov * 0.07);
          styledTile = mix(styledTile, accent.rgb, sel * 0.16);
          float fineCoast = lineAlpha(tileCoastPx, 0.6) * smoothstep(2.6, 5.2, zoom);
          styledTile = mix(styledTile, mix(lineColor.rgb, accent.rgb, clamp(selRaw * 2.0, 0.0, 1.0)), fineCoast * 0.78);
        } else {
          float reliefMod = 1.0 + relief * mix(0.24, 0.04, smoothstep(5.0, 9.5, zoom)) * (basemapStyle < 2.5 ? 1.0 : 0.35);
          styledTile = tc * reliefMod;
          styledTile = mix(styledTile, accent.rgb, sel * 0.12);
          styledTile = mix(styledTile, lineColor.rgb, hov * 0.05);
        }
        col = mix(col, styledTile, tileCov);
      }
    }
  }

  float coarseFade = 1.0 - tileCov * smoothstep(4.5, 7.2, zoom);
  float photoMode = step(1.5, basemapStyle);

  // Rivers & Admin-1 lines.
  col = mix(col, waterLine.rgb, lineAlpha(riverPx, 0.45) * riverFade * land * 0.58 * coarseFade * (1.0 - photoMode * 0.72));
  col = mix(col, lineColor.rgb, lineAlpha(adminPx, 0.4) * adminFade * 0.24 * land * mix(1.0, 0.45, smoothstep(6.5, 11.0, zoom)) * (1.0 - photoMode * 0.65));

  // Graticule, Equator, Tropics & Polar Circles.
  float grid = max(lineAlpha(gLonPx, 0.35), lineAlpha(gLatPx, 0.35)) * 0.07;
  grid = max(grid, lineAlpha(tropicPx, 0.35) * 0.055 * (1.0 - step(0.5, fract(lonDeg * 0.35))));
  grid = max(grid, lineAlpha(eqPx, 0.45) * 0.12);
  col = mix(col, lineColor.rgb, grid * showGrid * mix(1.0, 0.45, photoMode * tileCov));

  // Country borders & coastlines (fade coarse 8K SDF coastline cleanly once HD tiles take over).
  float bw = mix(0.45, 0.72, smoothstep(2.0, 6.5, zoom));
  float border = lineAlpha(borderPx, bw) * showBorders;
  float selEdge = clamp(sel * 3.0, 0.0, 1.0);
  col = mix(col, mix(lineColor.rgb, accent.rgb, selEdge), border * mix(0.36, 0.96, selEdge) * (1.0 - photoMode * tileCov * 0.55));

  float coastW = mix(0.4, 0.68, smoothstep(2.0, 6.5, zoom));
  float coast = lineAlpha(coastPx, coastW);
  float selCoast = clamp(selRaw * 2.0, 0.0, 1.0);
  col = mix(col, mix(lineColor.rgb, accent.rgb, selCoast), coast * mix(0.42, 0.95, selCoast) * coarseFade * (1.0 - photoMode * 0.85));

  // Cloud deck + soft shadow.
  float cloudAlpha = 0.0;
  float cloudFade = showClouds * (1.0 - smoothstep(4.2, 6.8, zoom));
  if (cloudFade > 0.001) {
    vec2 cuv = vec2(fract(uv.x + cloudDrift), uv.y);
    float cVal = textureGrad(cloudsTex, cuv, dx, dy).r;
    cloudAlpha = smoothstep(0.24, 0.88, cVal) * cloudFade;
    if (sunlight > 0.001) {
      vec2 suv = vec2(fract(cuv.x - 0.0022 * sunDir.x), clamp(cuv.y + 0.0022 * sunDir.z, 0.0, 1.0));
      float cShad = textureGrad(cloudsTex, suv, dx, dy).r;
      float shad = smoothstep(0.32, 0.85, cShad) * cloudFade * smoothstep(-0.05, 0.25, dot(n, sunDir));
      col *= 1.0 - shad * 0.22 * sunlight;
    }
    vec3 cloudCol = mix(mix(lineColor.rgb, vec3(1.0), 0.75), glowColor.rgb, 0.16);
    col = mix(col, cloudCol, cloudAlpha * 0.52);
  }

  // ------------------------------------------------------------ lighting
  vec3 viewDir = normalize(camPos - n);
  vec3 key = normalize(-0.45 * camRight + 0.55 * camUp - 0.70 * camFwd);
  float studioBase = mix(0.72, 0.90, photoMode * tileCov);
  float studio = studioBase + mix(0.38, 0.14, photoMode * tileCov) * max(dot(n, key), 0.0);
  float limb = pow(clamp(dot(n, viewDir), 0.0, 1.0), 0.35);

  float sunDot = dot(n, sunDir);
  float day = smoothstep(-0.10, 0.10, sunDot);
  float lightMix = mix(studio, mix(0.28, 1.12, day), sunlight);
  col *= lightMix * mix(mix(0.55, 0.78, photoMode * tileCov), 1.0, limb);

  if (sunlight > 0.001) {
    // Solar specular ocean glint.
    float waterMask = (1.0 - land) * (1.0 - I.b) * (1.0 - cloudAlpha * 0.85);
    vec3 halfV = normalize(sunDir + viewDir);
    float spec = pow(max(dot(n, halfV), 0.0), 52.0) * smoothstep(-0.02, 0.22, sunDot);
    col += mix(glowColor.rgb, vec3(1.0), 0.55) * spec * waterMask * 0.30 * sunlight;

    // Hybrid night city lights in theme accent, slightly muted under dense clouds.
    float night = (1.0 - day) * sunlight;
    float lights = pow(I.g, 1.35) * night * (1.0 - cloudAlpha * 0.45);
    col += accent.rgb * lights * 0.90;

    // Twilight golden/atmosphere band.
    col = mix(col, glowColor.rgb, sunlight * exp(-abs(sunDot) / 0.05) * 0.11);
  }

  // Geomagnetic aurora ovals around magnetic poles (80.7N, 72.7W).
  if (auroraPower > 0.001) {
    vec3 magPole = normalize(vec3(0.048, -0.154, 0.987));
    float mlat = abs(asin(clamp(dot(n, magPole), -1.0, 1.0))) * (180.0 / PI);
    float ovalCenter = mix(68.5, 58.5, auroraPower);
    float ovalWidth = mix(3.4, 5.2, auroraPower);
    float band = exp(-pow((mlat - ovalCenter) / ovalWidth, 2.0));
    if (band > 0.01) {
      float maz = atan(n.y, n.x) * 6.0 + cloudDrift * 60.0;
      float curtain = 0.55 + 0.45 * sin(maz + 2.0 * sin(maz * 0.5 + n.z * 8.0)) * cos(maz * 1.7 - n.x * 5.0);
      float nightWeight = mix(0.82, smoothstep(0.15, -0.20, sunDot), sunlight);
      float aur = band * curtain * nightWeight * (0.38 + 0.62 * auroraPower);
      vec3 aurCol = mix(vec3(0.18, 0.96, 0.58), vec3(0.64, 0.32, 0.96), smoothstep(ovalCenter - 1.5, ovalCenter + 4.0, mlat));
      col += aurCol * aur * 0.78;
    }
  }

  // Fresnel rim atmosphere.
  float rim = pow(1.0 - clamp(dot(n, viewDir), 0.0, 1.0), 3.0);
  col = mix(col, glowColor.rgb, rim * 0.45);

  vec4 outc = cover > 0.0 ? vec4(col, 1.0) * cover + space * (1.0 - cover) : space;
  fragColor = outc * intro * qt_Opacity;
}
