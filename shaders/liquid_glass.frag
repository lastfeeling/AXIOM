#include <flutter/runtime_effect.glsl>

// Auto-bound by Impeller ImageFilter.shader to physical pixel bounds of the ClipRRect.
uniform vec2 uSize;
// 0.0..1.0 active optical strength (1.0 for floating dock pill, animated 0..1 for raised droplet lens).
uniform float uPress;
// 0.0 = Light theme, 1.0 = Dark theme.
uniform float uIsDark;
// -1.0..1.0 smoothed horizontal velocity for subtle specular shift.
uniform float uVelocityX;
// 0.0 = FlClash Pill Dock Glass (inward bevel refraction + adaptive contrast tint),
// 1.0 = FlClash Raised Lens (outward iOS-27 refraction + prismatic dispersion).
uniform float uMode;
// 0.0 = Standard tier (zero channel parting, lightweight), 1.0 = Ultra tier (full dispersion + adaptive luma).
uniform float uUltra;
// Device pixel ratio (physical px per logical dp) so bevel/hairline/dispersion are exact in dp.
uniform float uDpr;

uniform sampler2D uTexture;

out vec4 fragColor;

const vec3 kLuma = vec3(0.2126, 0.7152, 0.0722);

vec4 sampleSafe(vec2 posPx) {
  vec2 safeSize = max(uSize, vec2(1.0));
  vec2 clamped = clamp(posPx, vec2(0.5), max(safeSize - vec2(0.5), vec2(1.0)));
  vec2 uv = clamped / safeSize;
#ifdef IMPELLER_TARGET_OPENGLES
  uv.y = 1.0 - uv.y;
#endif
  return texture(uTexture, uv);
}

// FlClash / iOS-27 two-tier optical Liquid Glass Fragment Shader.
// Single-exit `main()` for 100% Android Vulkan + OpenGL ES + Windows Direct3D compatibility.
void main() {
  vec2 safeSize = max(uSize, vec2(2.0));
  vec2 coord = FlutterFragCoord().xy;
  vec2 halfSz = safeSize * 0.5;
  vec2 p = coord - halfSz;
  float r = min(halfSz.x, halfSz.y);
  float segHalf = max(halfSz.x - r, 0.0);

  // Capsule SDF & outward normal
  vec2 dVec = p - vec2(clamp(p.x, -segHalf, segHalf), 0.0);
  float dist = length(dVec);
  float sd = dist - r;
  vec2 normal = dist > 0.001 ? (dVec / dist) : vec2(0.0, -1.0);

  float inside = smoothstep(1.0, -1.0, sd);
  vec4 finalOut = vec4(0.0);

  if (inside > 0.001) {
    float depth = max(-sd, 0.0);
    float dpr = max(uDpr, 1.0);
    float press = clamp(uPress, 0.0, 1.0);
    bool isDark = uIsDark > 0.5;
    bool isLens = uMode > 0.5;
    bool isUltra = uUltra > 0.5;

    float kLine = 0.67 * dpr;
    vec2 shift = vec2(0.0);

    if (isLens) {
      // Raised iOS-27 optical lens: bends outward along its normal so content
      // right under the meniscus rim wraps smoothly around the curved edge.
      float bevelPx = max(min(5.5 * dpr, r * 0.5), 1.0);
      float outward = 4.3 * dpr * press;
      shift = normal * outward * smoothstep(0.0, bevelPx, depth)
          * (1.0 - smoothstep(bevelPx, max(r, bevelPx + 1.0), depth));
      // Subtle center optical lift aligned with magnified tab glyphs
      float centerZoom = 0.08 * press * smoothstep(0.0, bevelPx * 1.8, depth);
      shift -= p * centerZoom;
    } else {
      // Floating pill dock glass: circular-profile bevel curving content inward at the rim
      float bevelPx = max(min(20.0 * dpr, r * 0.5), 1.0);
      float rise = 1.0 - clamp(depth / bevelPx, 0.0, 1.0);
      float refractMax = min(24.0 * dpr, r * 0.70) * press;
      float bevelDepth = refractMax * (1.0 - sqrt(max(1.0 - rise * rise, 0.0)));
      shift = -normal * bevelDepth;
    }

    vec4 base = sampleSafe(coord + shift);

    // Ultra-tier prismatic R/B channel parting along the curved meniscus rim
    if (isLens && isUltra && press > 0.05) {
      float partReach = 10.0 * dpr;
      float partHold = 7.0 * dpr;
      if (depth < partReach) {
        float disp = 6.2 * dpr * press;
        vec2 part = normal.yx * 0.5 * disp
            * (0.6 + 0.4 * abs(normal.y) * max(1.0 - depth / max(partHold, 1.0), 0.0))
            * (1.0 - smoothstep(partHold, partReach, depth));
        vec4 sR = sampleSafe(coord + shift + part);
        vec4 sB = sampleSafe(coord + shift - part);
        base = vec4(sR.r, base.g, sB.b, max(base.a, max(sR.a, sB.a)));
      }
    }

    float alpha = max(base.a, 1e-4);
    vec3 color = base.rgb / alpha;

    // Optical saturation & brightness calibration (iOS 27 / FlClash style)
    float sat = isLens ? 1.06 : (isDark ? 1.92 : 2.10);
    float bright = isLens ? (isDark ? 1.28 : 1.02) : 1.0;
    color = mix(vec3(dot(color, kLuma)), color, sat) * bright;

    // Gentle shading at rounded horizontal ends of the raised lens
    if (isLens) {
      float endShade = 0.045 * press * abs(normal.x) * exp(-depth / max(3.0 * dpr, 1.0));
      color *= (1.0 - endShade);
    }

    // Glass body tint with adaptive luma contrast on dock pill (so icons remain crisp over any card)
    vec3 tintRgb = isDark ? vec3(0.17, 0.19, 0.23) : vec3(0.96, 0.96, 0.97);
    float tintA = isLens
        ? (isDark ? 0.08 : 0.10) * press
        : (isDark ? 0.52 : 0.60);

    if (!isLens && isUltra) {
      vec4 behind = sampleSafe(halfSz)
          + sampleSafe(halfSz * vec2(0.45, 0.65))
          + sampleSafe(halfSz * vec2(1.55, 0.65))
          + sampleSafe(halfSz * vec2(0.45, 1.35))
          + sampleSafe(halfSz * vec2(1.55, 1.35));
      behind *= 0.2;
      float behindLuma = dot(behind.rgb / max(behind.a, 1e-4), kLuma);
      float tintLuma = dot(tintRgb, kLuma);
      float contrastSign = isDark ? -1.0 : 1.0;
      float clash = clamp((contrastSign * (tintLuma - behindLuma) - 0.30) / 0.50, 0.0, 1.0);
      tintA = tintA + (1.0 - tintA) * clash * 0.38;
    }

    float coverage = base.a * (1.0 - tintA) + tintA;
    vec3 glass = color * base.a * (1.0 - tintA) + tintRgb * tintA;

    // iOS 27 top & bottom curved specular rim highlight (tilts subtly with horizontal velocity)
    float within = max(depth - kLine, 0.0);
    float rimWidthPx = max((isLens ? 1.15 : 1.35) * dpr, 1.0);
    float rimTailPx = 4.2 * dpr;
    float velBias = clamp(1.0 + uVelocityX * normal.x * 0.22, 0.75, 1.25);
    float facing = isLens
        ? smoothstep(0.62, 0.95, abs(normal.y))
        : (normal.y * normal.y);
    float band = clamp(1.0 - within / rimWidthPx, 0.0, 1.0);
    float tail = clamp(1.0 - within / rimTailPx, 0.0, 1.0);
    float rimStrength = isLens
        ? (isDark ? 0.34 : 0.62) * press
        : (isDark ? 0.34 : 0.56);
    float shine = min(rimStrength * facing * velBias * mix(band, tail, 0.18), 1.0);
    glass += (vec3(coverage) - 0.65 * glass) * shine;

    // Subtle 0.67dp iOS 27 outer glass hairline
    float line = clamp((kLine - depth) + 0.5, 0.0, 1.0);
    float hairlineAlpha = isLens
        ? 0.40 * press
        : (isDark ? 0.28 : 0.32);
    if (line > 0.0 && hairlineAlpha > 0.0) {
      vec4 under = sampleSafe(coord);
      vec3 darkEdge = max(under.rgb - 0.28 * under.a, 0.24 * under.rgb);
      glass = mix(glass, mix(under.rgb, darkEdge, hairlineAlpha), line);
      coverage = mix(coverage, under.a, line);
    }

    finalOut = vec4(min(glass, vec3(coverage)), coverage) * inside;
  }

  fragColor = finalOut;
}
