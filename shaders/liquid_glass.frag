#include <flutter/runtime_effect.glsl>

// Mandatory first uniform bound automatically by Impeller to the full backdrop texture size (physical px).
uniform vec2 uSize;
// Exact physical screen-space rect of this glass capsule: (leftPx, topPx, widthPx, heightPx).
uniform vec4 uRect;
// 0.0 = Floating Liquid Glass Dock, 1.0 = Crystal Water-Droplet Optical Lens
uniform float uMode;
// 0.0..1.0 tactile finger press swell & concentric ripple intensity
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

// 9-tap circular optical frost blur in physical pixel coordinates
vec4 sampleFrostedPx(vec2 screenPx, float radiusPx) {
  vec4 acc = sampleScreenPx(screenPx) * 0.24;
  acc += sampleScreenPx(screenPx + vec2( radiusPx,  0.0)) * 0.11;
  acc += sampleScreenPx(screenPx + vec2(-radiusPx,  0.0)) * 0.11;
  acc += sampleScreenPx(screenPx + vec2( 0.0,  radiusPx)) * 0.11;
  acc += sampleScreenPx(screenPx + vec2( 0.0, -radiusPx)) * 0.11;
  float d = radiusPx * 1.15;
  acc += sampleScreenPx(screenPx + vec2( d,  d)) * 0.08;
  acc += sampleScreenPx(screenPx + vec2(-d,  d)) * 0.08;
  acc += sampleScreenPx(screenPx + vec2( d, -d)) * 0.08;
  acc += sampleScreenPx(screenPx + vec2(-d, -d)) * 0.08;
  return acc;
}

void main() {
  vec2 fragPx = FlutterFragCoord().xy;
  vec2 rectSize = max(uRect.zw, vec2(1.0));
  vec2 localPx = fragPx - uRect.xy;
  vec2 localUv = clamp(localPx / rectSize, vec2(0.0), vec2(1.0));
  vec2 halfSize = rectSize * 0.5;
  vec2 p = localPx - halfSize;

  float r = min(uRadiusPx, min(halfSize.x, halfSize.y) - 0.5);
  float dist = sdRoundedBox(p, halfSize - vec2(0.5), r);

  // Analytical SDF gradient = outward surface normal of this exact capsule in local space
  vec2 eps = vec2(1.0, 0.0);
  vec2 grad = vec2(
    sdRoundedBox(p + eps.xy, halfSize - vec2(0.5), r) - sdRoundedBox(p - eps.xy, halfSize - vec2(0.5), r),
    sdRoundedBox(p + eps.yx, halfSize - vec2(0.5), r) - sdRoundedBox(p - eps.yx, halfSize - vec2(0.5), r)
  );
  vec2 normal = length(grad) > 0.0001 ? normalize(grad) : vec2(0.0, -1.0);

  if (uMode < 0.5) {
    // =========================================================================
    // MODE 0: Floating CoolApk / iOS 26 Liquid Glass Dock Capsule
    // Real pixel-accurate SDF curved bezel refraction + smooth frosted glass
    // =========================================================================
    float rimWidth = max(rectSize.y * 0.30, 14.0);
    float edgeT = clamp(1.0 - (max(-dist, 0.0) / rimWidth), 0.0, 1.0);
    float refractCurve = edgeT * edgeT * edgeT;

    // Gentle physical optical bend along curved glass bezel (never over-stretches!)
    vec2 bendPx = -normal * (refractCurve * (rectSize.y * 0.13));
    vec2 chromaPx = -normal * (refractCurve * 2.2);
    float blurPx = max(rectSize.y * 0.062, 4.0);

    vec2 samplePos = fragPx + bendPx;
    float rCh = sampleFrostedPx(samplePos + chromaPx, blurPx).r;
    float gCh = sampleFrostedPx(samplePos, blurPx).g;
    float bCh = sampleFrostedPx(samplePos - chromaPx, blurPx).b;
    vec3 refracted = vec3(rCh, gCh, bCh);

    // High-translucency clean liquid glass tint
    vec3 tint = uIsDark > 0.5
      ? vec3(0.09, 0.13, 0.21)
      : vec3(0.98, 0.99, 1.0);
    float tintAlpha = uIsDark > 0.5 ? 0.34 : 0.38;
    vec3 col = mix(refracted, tint, tintAlpha);

    // Top-left glossy curved specular rim + subtle bottom bounce light
    float topLight = clamp(dot(-normal, normalize(vec2(-0.32, 1.0))), 0.0, 1.0);
    float botLight = clamp(dot(-normal, normalize(vec2(0.22, -1.0))), 0.0, 1.0);
    float rimBand = smoothstep(0.62, 0.99, edgeT);
    float specBoost = (uIsDark > 0.5 ? 0.32 : 0.65) * topLight + (uIsDark > 0.5 ? 0.12 : 0.24) * botLight;
    col += vec3(1.0) * rimBand * specBoost;

    // Soft glass sheen across top 24% of the dock bar
    float topSheen = smoothstep(0.26, 0.0, localUv.y) * (uIsDark > 0.5 ? 0.06 : 0.12);
    col += vec3(1.0) * topSheen;

    fragColor = vec4(clamp(col, 0.0, 1.0), 1.0);
  } else {
    // =========================================================================
    // MODE 1: Crystal-Clear Transparent Water-Droplet Optical Lens
    // Real pixel-accurate spherical convex magnification + curved meniscus prism
    // =========================================================================
    float minDim = min(rectSize.x, rectSize.y);
    float depthIn = max(-dist, 0.0);
    float rimThick = max(minDim * (0.34 + uPress * 0.06), 14.0);
    float edge = clamp(1.0 - (depthIn / rimThick), 0.0, 1.0);
    float edgePow = edge * edge * edge;

    // 1. Spherical convex magnification centered strictly on THIS water droplet
    vec2 fromCenterPx = localPx - halfSize;
    float magFactor = 0.075 + uPress * 0.085 + uStretch * 0.035;
    vec2 magShiftPx = -fromCenterPx * (magFactor * (1.0 - edgePow * 0.65));

    // 2. Curved water-meniscus edge refraction (bends pixels cleanly at the perimeter)
    float bendAmpPx = (0.20 + uPress * 0.13 + uStretch * 0.08) * minDim;
    vec2 edgeBendPx = -normal * (edgePow * bendAmpPx);

    // 3. Concentric water-ripple refraction wave on finger press!
    vec2 ripplePx = vec2(0.0);
    if (uPress > 0.01) {
      vec2 centeredNorm = fromCenterPx / max(halfSize, vec2(1.0));
      float rNorm = length(centeredNorm * vec2(0.8, 1.0));
      float ring = sin((rNorm - uPress * 0.72) * 16.0) * exp(-abs(rNorm - uPress * 0.72) * 4.5);
      vec2 dir = rNorm > 0.001 ? normalize(centeredNorm) : vec2(0.0);
      ripplePx = dir * (ring * uPress * minDim * 0.045);
    }

    vec2 targetPx = fragPx + magShiftPx + edgeBendPx + ripplePx;

    // 4. Vivid optical prism RGB chromatic dispersion along the curved water meniscus
    float dispPx = (1.8 + uPress * 2.4 + uStretch * 1.6) * (edge * edge);
    vec2 dispVecPx = -normal * dispPx;
    float cR = sampleScreenPx(targetPx + dispVecPx * 1.15).r;
    float cG = sampleScreenPx(targetPx).g;
    float cB = sampleScreenPx(targetPx - dispVecPx * 1.25).b;
    vec3 col = vec3(cR, cG, cB);

    // Subtle crystal clarity boost + delicate sapphire-water tint inside the bead
    vec3 waterTint = uIsDark > 0.5
      ? vec3(0.35, 0.62, 1.0)
      : vec3(0.90, 0.95, 1.0);
    col = mix(col, waterTint, (uIsDark > 0.5 ? 0.10 : 0.14) + uPress * 0.06);

    // 5. Fresnel glossy rim + curved top water crescent + bottom internal caustic bounce
    float fresnel = smoothstep(0.48, 0.99, edge);
    float topSpec = clamp(dot(-normal, normalize(vec2(-0.26, 1.0))), 0.0, 1.0);
    float botCaustic = clamp(dot(-normal, normalize(vec2(0.18, -1.0))), 0.0, 1.0);

    vec2 specCoord = vec2((localUv.x - 0.5) * 1.55, (localUv.y - 0.16) * 5.2);
    float crescent = exp(-dot(specCoord, specCoord) * 2.6) * smoothstep(0.34, 0.04, localUv.y);

    vec3 causticColor = uIsDark > 0.5 ? vec3(0.42, 0.76, 1.0) : vec3(0.22, 0.55, 1.0);
    col += vec3(1.0) * fresnel * ((uIsDark > 0.5 ? 0.50 : 0.72) * topSpec + 0.12 + uPress * 0.20);
    col += causticColor * fresnel * botCaustic * (0.28 + uPress * 0.24);
    col += vec3(1.0) * crescent * ((uIsDark > 0.5 ? 0.32 : 0.50) + uPress * 0.18);

    // Crisp specular surface-tension border ring
    float hairline = smoothstep(-2.4, -0.3, dist);
    col = mix(col, vec3(1.0), hairline * (uIsDark > 0.5 ? 0.38 : 0.68));

    fragColor = vec4(clamp(col, 0.0, 1.0), 1.0);
  }
}
