#include <flutter/runtime_effect.glsl>

// Mandatory first uniform auto-bound by Impeller to the filtered texture size (physical px).
uniform vec2 uSize;
// Droplet center normalized to child bounds (0..1, 0..1)
uniform vec2 uDropCenterNorm;
// Droplet half-size normalized to child bounds (0..0.5, 0..0.5)
uniform vec2 uDropHalfSizeNorm;
// 0.0..1.0 active optical lens progress (only active while pressing, dragging, or gliding)
uniform float uPress;
// 0.0 = Light theme, 1.0 = Dark theme
uniform float uIsDark;
// -1.0..1.0 smoothed horizontal glide velocity
uniform float uVelocityX;

// Mandatory first sampler auto-bound by Impeller to the transparent Icon+Label Row texture.
uniform sampler2D uTexture;

out vec4 fragColor;

vec4 sampleSafe(vec2 posPx) {
  vec2 safeSize = max(uSize, vec2(1.0));
  vec2 clamped = clamp(posPx, vec2(0.5), max(safeSize - vec2(0.5), vec2(1.0)));
  vec2 uv = clamped / safeSize;
#ifdef IMPELLER_TARGET_OPENGLES
  uv.y = 1.0 - uv.y;
#endif
  return texture(uTexture, uv);
}

vec4 overPremul(vec4 dst, vec3 srcRgb, float srcA) {
  float a = clamp(srcA, 0.0, 1.0);
  vec3 outRgb = dst.rgb * (1.0 - a) + srcRgb * a;
  float outA = dst.a * (1.0 - a) + a;
  return vec4(min(outRgb, vec3(outA)), outA);
}

// 1:1 port of compose-liquid-glass-nav-bar LIQUID_DROPLET_LENS_AGSL:
// C1-smooth exact capsule-segment SDF optical refraction lens applied ONLY to the
// transparent icon/label row (zero border slices, zero horizontal crease, zero dark overlap).
void main() {
  vec2 safeSize = max(uSize, vec2(1.0));
  vec2 coord = FlutterFragCoord().xy;
  vec2 dropCenter = uDropCenterNorm * safeSize;
  vec2 dropHalfSize = max(uDropHalfSizeNorm * safeSize, vec2(4.0));

  vec2 p = coord - dropCenter;
  float r = min(dropHalfSize.x, dropHalfSize.y);
  float segHalf = max(dropHalfSize.x - r, 0.0);

  // C1-smooth exact capsule-segment SDF (no step()/sign() discontinuity)
  vec2 dVec = p - vec2(clamp(p.x, -segHalf, segHalf), 0.0);
  float dist = length(dVec);
  float sd = dist - r;
  vec2 normal = dist > 0.001 ? (dVec / dist) : vec2(0.0, 0.0);

  float inside = smoothstep(1.2, -1.2, sd);
  vec4 baseColor = sampleSafe(coord);
  vec4 finalColor = baseColor;

  if (inside > 0.001 && uPress > 0.004) {
    // Convex optical lens: crisp in center, smooth meniscus bend near outer rim
    float meniscusT = smoothstep(r * 0.42, r, dist);
    float refrAmount = 10.5 * uPress;
    float bendMag = meniscusT * meniscusT * refrAmount;
    float centerZoom = 0.085 * uPress;

    vec2 refractedCoord = coord - p * centerZoom - normal * bendMag;

    // Delicate diagonal RGB prismatic dispersion on refracted icon strokes near rim
    float diag = (p.x * p.y) / max(dropHalfSize.x * dropHalfSize.y, 1.0);
    vec2 disp = -normal * bendMag * (0.42 * uPress * diag);

    vec4 refrColor;
    if (length(disp) > 0.15) {
      vec4 sR = sampleSafe(refractedCoord + disp);
      vec4 sG = sampleSafe(refractedCoord);
      vec4 sB = sampleSafe(refractedCoord - disp);
      float outA = max(sG.a, max(sR.a, sB.a));
      refrColor = vec4(min(vec3(sR.r, sG.g, sB.b), vec3(outA)), outA);
    } else {
      refrColor = sampleSafe(refractedCoord);
    }

    // Soft curved top meniscus specular gloss
    float domeY = clamp((-p.y) / max(r, 1.0), 0.0, 1.0);
    float domeX = 1.0 - clamp(abs((p.x - uVelocityX * 10.0) / max(dropHalfSize.x * 0.90, 1.0)), 0.0, 1.0);
    float topGloss = pow(domeY, 2.2) * smoothstep(0.0, 0.78, domeX) * (uIsDark > 0.5 ? 0.16 : 0.28) * uPress;
    refrColor = overPremul(refrColor, vec3(1.0, 1.0, 1.0), topGloss);

    // Crisp 45-degree Fresnel crystalline rim highlight
    float depthIn = max(-sd, 0.0);
    float rimBand = smoothstep(2.4, 0.0, depthIn);
    float lightAngle = 0.7854 + uVelocityX * 0.22;
    vec2 lightDir = vec2(cos(lightAngle), sin(lightAngle));
    float fresnel = pow(abs(dot(normal, lightDir)), 1.3);
    float rimAlpha = rimBand * (0.28 + 0.62 * fresnel) * uPress;
    vec3 rimTint = uIsDark > 0.5 ? vec3(0.92, 0.97, 1.0) : vec3(1.0, 1.0, 1.0);
    refrColor = overPremul(refrColor, rimTint, rimAlpha);

    finalColor = mix(baseColor, refrColor, inside);
  }

  fragColor = finalColor;
}
