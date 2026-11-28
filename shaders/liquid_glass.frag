#include <flutter/runtime_effect.glsl>

// Mandatory first uniform bound automatically by Impeller to the full backdrop texture size (physical px).
uniform vec2 uSize;
// Exact physical screen-space rect of this glass capsule: (leftPx, topPx, widthPx, heightPx).
uniform vec4 uRect;
// 0.0 = Pure Transparent Crystal Glass Dock, 1.0 = Pure Transparent Water-Droplet Optical Lens
uniform float uMode;
// 0.0..1.0 tactile finger press swell & concentric water-ripple refraction
uniform float uPress;
// 0.0..1.0 horizontal drag / spring velocity fluid stretch
uniform float uStretch;
// 0.0 = Light theme, 1.0 = Dark theme
uniform float uIsDark;
// Physical corner radius in pixels
uniform float uRadiusPx;

// Mandatory first sampler bound automatically by Impeller to the live pixels behind BackdropFilter.
uniform sampler2D uTexture;

out vec4 fragColor;

float sdRoundedBox(vec2 p, vec2 b, float r) {
  vec2 q = abs(p) - b + vec2(r);
  return min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - r;
}

vec4 sampleScreenPx(vec2 screenPx) {
  vec2 uv = clamp(screenPx / max(uSize, vec2(1.0)), vec2(0.001), vec2(0.999));
#ifdef IMPELLER_TARGET_OPENGLES
  uv.y = 1.0 - uv.y;
#endif
  return texture(uTexture, uv);
}

// Ultra-light 5-tap micro-softening (keeps background crystal transparent, ZERO milky fog!)
vec4 sampleClearGlassPx(vec2 screenPx, float radiusPx) {
  if (radiusPx < 0.5) return sampleScreenPx(screenPx);
  vec4 acc = sampleScreenPx(screenPx) * 0.44;
  acc += sampleScreenPx(screenPx + vec2( radiusPx,  0.0)) * 0.14;
  acc += sampleScreenPx(screenPx + vec2(-radiusPx,  0.0)) * 0.14;
  acc += sampleScreenPx(screenPx + vec2( 0.0,  radiusPx)) * 0.14;
  acc += sampleScreenPx(screenPx + vec2( 0.0, -radiusPx)) * 0.14;
  return acc;
}

void main() {
  vec2 fragPx = FlutterFragCoord().xy;
  vec2 rectSize = max(uRect.zw, vec2(1.0));
  vec2 localPx = fragPx - uRect.xy;
  vec2 halfSize = rectSize * 0.5;
  vec2 p = localPx - halfSize;

  float r = min(uRadiusPx, min(halfSize.x, halfSize.y) - 0.5);
  float dist = sdRoundedBox(p, halfSize - vec2(0.5), r);

  // Analytical SDF gradient = outward normal of the capsule edge
  vec2 eps = vec2(1.0, 0.0);
  vec2 grad = vec2(
    sdRoundedBox(p + eps.xy, halfSize - vec2(0.5), r) - sdRoundedBox(p - eps.xy, halfSize - vec2(0.5), r),
    sdRoundedBox(p + eps.yx, halfSize - vec2(0.5), r) - sdRoundedBox(p - eps.yx, halfSize - vec2(0.5), r)
  );
  vec2 normal = length(grad) > 0.0001 ? normalize(grad) : vec2(0.0, -1.0);
  float depthIn = max(-dist, 0.0);

  if (uMode < 0.5) {
    // =========================================================================
    // MODE 0: Pure Crystal-Clear Transparent Liquid Glass Dock (ZERO white/solid fill!)
    // Background cards & text shine straight through with real curved rim refraction!
    // =========================================================================
    float rimWidth = max(rectSize.y * 0.24, 12.0);
    float edgeT = clamp(1.0 - (depthIn / rimWidth), 0.0, 1.0);
    float refractCurve = edgeT * edgeT * edgeT;

    // Real curved glass tube edge refraction + delicate RGB prism dispersion at bezel
    vec2 bendPx = -normal * (refractCurve * (rectSize.y * 0.14));
    vec2 chromaPx = -normal * (refractCurve * 2.4);
    float microBlurPx = max(rectSize.y * 0.012, 1.4);

    vec2 samplePos = fragPx + bendPx;
    float rCh = sampleClearGlassPx(samplePos + chromaPx, microBlurPx).r;
    float gCh = sampleClearGlassPx(samplePos, microBlurPx).g;
    float bCh = sampleClearGlassPx(samplePos - chromaPx, microBlurPx).b;
    vec3 col = vec3(rCh, gCh, bCh);

    // NO opaque background fill! Only realistic glass edge optical contour:
    // - Razor-thin subtle refractive rim shadow on light backgrounds so transparent glass reads clearly
    // - Razor-thin top specular reflection line on the outermost 4px of the curved bezel
    float outerThinRim = smoothstep(rimWidth * 0.26, 0.0, depthIn);
    float topLight = clamp(dot(-normal, normalize(vec2(-0.25, 1.0))), 0.0, 1.0);
    float botLight = clamp(dot(-normal, normalize(vec2(0.20, -1.0))), 0.0, 1.0);

    if (uIsDark > 0.5) {
      // Dark mode: pure transparent glass with crisp thin silver specular edge
      col += vec3(1.0) * outerThinRim * (0.24 * topLight + 0.09 * botLight);
    } else {
      // Light mode: subtle cool-glass total-internal-reflection edge contour + razor-thin top glint
      col *= 1.0 - outerThinRim * (0.065 * (1.0 - topLight) + 0.025);
      col += vec3(1.0) * smoothstep(3.5, 0.4, depthIn) * (0.55 * topLight + 0.15 * botLight);
    }

    fragColor = vec4(clamp(col, 0.0, 1.0), 1.0);
  } else {
    // =========================================================================
    // MODE 1: 100% Transparent Crystal Water-Droplet Optical Lens (ZERO white fill!)
    // Pure optical magnification + curved meniscus edge bending + prism dispersion + ripple!
    // =========================================================================
    float minDim = min(rectSize.x, rectSize.y);
    float rimThick = max(minDim * (0.28 + uPress * 0.06), 12.0);
    float edge = clamp(1.0 - (depthIn / rimThick), 0.0, 1.0);
    float edgePow = edge * edge * edge;

    // 1. Pure transparent spherical convex lens magnification inside the water bead
    vec2 fromCenterPx = localPx - halfSize;
    float magFactor = 0.095 + uPress * 0.095 + uStretch * 0.04;
    vec2 magShiftPx = -fromCenterPx * (magFactor * (1.0 - edgePow * 0.72));

    // 2. Strong curved water-meniscus refraction strictly along the outer curved perimeter
    float bendAmpPx = (0.24 + uPress * 0.14 + uStretch * 0.09) * minDim;
    vec2 edgeBendPx = -normal * (edgePow * bendAmpPx);

    // 3. Live concentric water-ripple refraction wave when finger presses down!
    vec2 ripplePx = vec2(0.0);
    if (uPress > 0.01) {
      vec2 centeredNorm = fromCenterPx / max(halfSize, vec2(1.0));
      float rNorm = length(centeredNorm * vec2(0.82, 1.0));
      float ring = sin((rNorm - uPress * 0.75) * 18.0) * exp(-abs(rNorm - uPress * 0.75) * 4.2);
      vec2 dir = rNorm > 0.001 ? normalize(centeredNorm) : vec2(0.0);
      ripplePx = dir * (ring * uPress * minDim * 0.055);
    }

    vec2 targetPx = fragPx + magShiftPx + edgeBendPx + ripplePx;

    // 4. Crisp RGB chromatic prism dispersion strictly at the curved water meniscus
    float dispPx = (2.4 + uPress * 2.8 + uStretch * 1.8) * (edge * edge);
    vec2 dispVecPx = -normal * dispPx;
    float cR = sampleScreenPx(targetPx + dispVecPx * 1.15).r;
    float cG = sampleScreenPx(targetPx).g;
    float cB = sampleScreenPx(targetPx - dispVecPx * 1.25).b;
    vec3 col = vec3(cR, cG, cB);

    // 5. ZERO milky white fill! Pure physical water-drop optics:
    //    - Thin curved refractive rim contrast (makes transparent water unmistakably tangible!)
    //    - Razor-sharp glossy specular arc strictly on the outer 5px top-left water meniscus
    //    - Subtle sapphire-cyan caustic focus strictly along the outer bottom edge
    float outerBand = smoothstep(rimThick * 0.36, 0.0, depthIn);
    float fineRim = smoothstep(4.5, 0.5, depthIn);
    float topLight = clamp(dot(-normal, normalize(vec2(-0.35, 1.0))), 0.0, 1.0);
    float botLight = clamp(dot(-normal, normalize(vec2(0.22, -1.0))), 0.0, 1.0);

    if (uIsDark > 0.5) {
      col += vec3(1.0) * fineRim * (0.55 * topLight + 0.14 + uPress * 0.22);
      col += vec3(0.35, 0.72, 1.0) * outerBand * botLight * (0.22 + uPress * 0.22);
    } else {
      // Realistic clear water bead on light surface:
      // subtle dark-refraction rim shadow along the bottom/sides + pinpoint white specular top glint!
      float darkContour = outerBand * (0.11 * botLight + 0.055 * (1.0 - topLight)) * (1.0 + uPress * 0.35);
      col *= (1.0 - darkContour);
      // Delicate sapphire-cyan chromatic caustic tint ONLY inside the thin lower refraction rim
      vec3 causticRim = vec3(0.16, 0.48, 0.96);
      col = mix(col, causticRim, outerBand * botLight * (0.09 + uPress * 0.10));
      // Razor-thin pure white glossy highlight ONLY along the outermost 4px upper curve
      col += vec3(1.0) * fineRim * (0.78 * pow(topLight, 2.2) + 0.18 * botLight + uPress * 0.15);
    }

    fragColor = vec4(clamp(col, 0.0, 1.0), 1.0);
  }
}
