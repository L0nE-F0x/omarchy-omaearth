#version 440
// OmaEarth space backdrop: inertial stars on the celestial sphere, Milky Way,
// real Sun & phased Moon, and a soft theme-tinted gradient. Drawn by its own
// full-resolution ShaderEffect under the globe, skipping Earth's interior disc.

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
  mat4 qt_Matrix;
  float qt_Opacity;
  vec2 viewSize;
  float tanHalfFov;
  vec3 camPos;
  vec3 camRight;
  vec3 camUp;
  vec3 camFwd;
  vec3 sunDir;
  vec3 moonDir;
  float moonPhase;
  float sunlight;
  float gmst;          // Greenwich Mean Sidereal Time (radians)
  float time;          // seconds; frozen when idle
  float twinkle;       // 0..1
  float milkyway;      // 0..1
  float lightTheme;    // 0 dark, 1 light
  float intro;
  vec4 spaceColor;
  vec4 starColor;      // theme foreground
  vec4 glowColor;
  vec4 accent;
};

vec3 hash33(vec3 p) {
  p = fract(p * vec3(0.1031, 0.1030, 0.0973));
  p += dot(p, p.yxz + 33.33);
  return fract((p.xxy + p.yxx) * p.zyx);
}

float hash13(vec3 p) {
  p = fract(p * 0.1031);
  p += dot(p, p.zyx + 31.32);
  return fract((p.x + p.y) * p.z);
}

float vnoise(vec3 p) {
  vec3 i = floor(p);
  vec3 f = fract(p);
  f = f * f * (3.0 - 2.0 * f);
  float a = hash13(i), b = hash13(i + vec3(1, 0, 0));
  float c = hash13(i + vec3(0, 1, 0)), d = hash13(i + vec3(1, 1, 0));
  float e = hash13(i + vec3(0, 0, 1)), g = hash13(i + vec3(1, 0, 1));
  float h = hash13(i + vec3(0, 1, 1)), k = hash13(i + vec3(1, 1, 1));
  return mix(mix(mix(a, b, f.x), mix(c, d, f.x), f.y), mix(mix(e, g, f.x), mix(h, k, f.x), f.y), f.z);
}

float fbm(vec3 p) {
  float s = 0.0, a = 0.5;
  for (int i = 0; i < 4; i++) { s += a * vnoise(p); p = p * 2.07 + 11.3; a *= 0.5; }
  return s;
}

void toFace(vec3 d, out float face, out vec2 uv) {
  vec3 a = abs(d);
  if (a.x >= a.y && a.x >= a.z) { face = d.x > 0.0 ? 0.0 : 1.0; uv = d.yz / a.x; }
  else if (a.y >= a.z)         { face = d.y > 0.0 ? 2.0 : 3.0; uv = d.xz / a.y; }
  else                          { face = d.z > 0.0 ? 4.0 : 5.0; uv = d.xy / a.z; }
}

vec3 fromFace(float face, vec2 uv) {
  float s = mod(face, 2.0) < 0.5 ? 1.0 : -1.0;
  if (face < 1.5) return normalize(vec3(s, uv.x, uv.y));
  if (face < 3.5) return normalize(vec3(uv.x, s, uv.y));
  return normalize(vec3(uv.x, uv.y, s));
}

vec3 temperature(float t) {
  vec3 hot = vec3(0.70, 0.80, 1.00);
  vec3 mid = vec3(1.00, 0.98, 0.95);
  vec3 cool = vec3(1.00, 0.80, 0.60);
  return t < 0.5 ? mix(hot, mid, smoothstep(0.0, 0.5, t)) : mix(mid, cool, smoothstep(0.5, 1.0, t));
}

vec3 starLayer(vec3 d, float pixAng, float N, float prob, float gain, float seed, float band) {
  float face; vec2 uv;
  toFace(d, face, uv);
  vec2 g = (uv * 0.5 + 0.5) * N;
  vec2 c0 = floor(g);
  vec3 acc = vec3(0.0);
  for (int j = -1; j <= 1; j++) {
    for (int i = -1; i <= 1; i++) {
      vec2 c = c0 + vec2(float(i), float(j));
      if (c.x < 0.0 || c.y < 0.0 || c.x >= N || c.y >= N) continue;
      vec3 h = hash33(vec3(c, face * 131.0 + seed));
      if (h.z > prob * (1.0 + 1.6 * band)) continue;
      vec3 h2 = hash33(vec3(c.yx + 17.0, face * 71.0 + seed * 3.0));
      vec2 suv = ((c + 0.15 + 0.7 * h.xy) / N) * 2.0 - 1.0;
      vec3 s = fromFace(face, suv);
      float dpx = length(d - s) / pixAng;
      if (dpx > 4.0) continue;
      float b = pow(h2.x, 7.0);
      float lum = gain * (0.10 + 0.9 * b);
      float tw = h2.z > 0.94 ? 1.0 + 0.45 * twinkle * sin(time * (1.3 + 2.4 * h2.y) + h2.x * 40.0) : 1.0;
      float sig = 0.48 + 0.75 * b;
      float core = exp(-0.5 * dpx * dpx / (sig * sig));
      float glow = b > 0.35 ? 0.10 * b * exp(-0.5 * dpx * dpx / (sig * sig * 7.0)) : 0.0;
      acc += temperature(h2.y) * lum * tw * (core + glow);
    }
  }
  return acc;
}

void main() {
  vec2 p = (qt_TexCoord0 - 0.5) * viewSize;
  float k = tanHalfFov / max(1.0, viewSize.y * 0.5);
  vec3 d = normalize(p.x * k * camRight - p.y * k * camUp + camFwd);
  // Compute derivative in uniform control flow before early-out.
  float pixAng = max(length(dFdx(d)), length(dFdy(d)));
  pixAng = max(pixAng, 1e-5);

  // Skip all star/Milky Way math inside the opaque Earth disc.
  float bOcc = dot(camPos, d);
  float perp2Occ = dot(camPos, camPos) - bOcc * bOcc;
  if (bOcc < 0.0 && perp2Occ < 0.992) {
    fragColor = vec4(spaceColor.rgb, 1.0) * qt_Opacity;
    return;
  }

  // Rotate Earth-fixed view ray into celestial inertial space via GMST.
  float cg = cos(gmst);
  float sg = sin(gmst);
  vec3 dSky = vec3(d.x * cg - d.y * sg, d.x * sg + d.y * cg, d.z);

  vec2 q = qt_TexCoord0 - 0.5;
  float r = length(q * vec2(viewSize.x / max(1.0, viewSize.y), 1.0));
  vec3 bg = spaceColor.rgb;
  float vign = smoothstep(0.25, 1.1, r);
  vec3 col = mix(mix(bg, glowColor.rgb, 0.035 * (1.0 - lightTheme)), bg * mix(0.78, 0.96, lightTheme), vign);

  // Milky Way along a fixed galactic plane in celestial space.
  vec3 gN = normalize(vec3(0.32, -0.46, 0.83));
  vec3 gC = normalize(cross(gN, vec3(0.0, 0.0, 1.0)));
  float lat = dot(dSky, gN);
  float band = exp(-lat * lat / (2.0 * 0.12 * 0.12));
  float wide = exp(-lat * lat / (2.0 * 0.28 * 0.28));
  float n = fbm(dSky * 3.2);
  float dust = smoothstep(0.42, 0.62, fbm(dSky * 7.5 + 5.0));
  float core = 0.6 + 0.8 * pow(max(dot(dSky, gC), 0.0), 2.0);
  float mw = (band * (0.45 + 0.9 * n) * (1.0 - 0.55 * dust * band) + wide * 0.25 * n) * core * milkyway;
  vec3 mwTint = mix(mix(starColor.rgb, glowColor.rgb, 0.55), accent.rgb, 0.12);
  float starsOn = 1.0 - lightTheme * 0.7;
  col = mix(col, mwTint, clamp(mw * 0.055 * starsOn, 0.0, 0.2));

  // Three depth tiers of sub-pixel Gaussian stars.
  vec3 s = vec3(0.0);
  float bandStars = band * milkyway;
  s += starLayer(dSky, pixAng, 34.0, 0.55, 1.00, 1.0, bandStars * 0.3);
  s += starLayer(dSky, pixAng, 90.0, 0.45, 0.55, 2.0, bandStars);
  s += starLayer(dSky, pixAng, 210.0, 0.35, 0.30, 3.0, bandStars);
  vec3 tint = mix(vec3(1.0), starColor.rgb, 0.25);
  col += s * tint * starsOn * mix(1.0, -0.6, lightTheme);

  // Sun & phased Moon when astronomical sunlight is active on dark themes.
  if (sunlight > 0.01 && lightTheme < 0.5) {
    if (dot(d, sunDir) > 0.7) {
      float sAng = length(d - sunDir);
      float sunDisc = smoothstep(0.009, 0.0055, sAng);
      float sunGlow = exp(-sAng * 18.0) * 0.45 + exp(-sAng * 4.5) * 0.11;
      vec3 sunCol = mix(vec3(1.0, 0.95, 0.85), glowColor.rgb, 0.25);
      col += (sunCol * sunGlow + vec3(1.0, 0.98, 0.92) * sunDisc) * sunlight;
    }
    if (dot(d, moonDir) > 0.9) {
      float mAng = length(d - moonDir);
      if (mAng < 0.012) {
        vec3 refUp = abs(moonDir.z) > 0.95 ? vec3(1.0, 0.0, 0.0) : vec3(0.0, 0.0, 1.0);
        vec3 mRight = normalize(cross(refUp, moonDir));
        vec3 mUp = cross(moonDir, mRight);
        vec2 md = vec2(dot(d - moonDir, mRight), dot(d - moonDir, mUp)) / 0.0068;
        float r2 = dot(md, md);
        if (r2 < 1.15) {
          float mz = sqrt(max(0.0, 1.0 - r2));
          vec3 mNorm = normalize(md.x * mRight + md.y * mUp - mz * moonDir);
          float mLit = smoothstep(-0.08, 0.14, dot(mNorm, sunDir));
          float mDisc = smoothstep(1.02, 0.84, sqrt(r2));
          col = mix(col, vec3(0.90, 0.93, 0.98) * (0.10 + 0.90 * mLit), mDisc * sunlight * 0.92);
        }
      }
    }
  }

  col = mix(spaceColor.rgb, col, intro);
  fragColor = vec4(col, 1.0) * qt_Opacity;
}
