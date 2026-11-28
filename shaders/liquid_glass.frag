#include <flutter/runtime_effect.glsl>

// Mandatory first uniform bound by Impeller to the backdrop texture size (physical px).
uniform vec2 uSize;
// 0.0 = Floating Liquid Glass Dock, 1.0 = Crystal Water-Droplet Optical Lens
uniform float uMode;
// 0.0..1.0 tactile finger press swell & ripple intensity
uniform float uPress;
// 0.0..1.0 horizontal drag / spring stretch velocity
uniform float uStretch;
// 0.0 = Light theme, 1.0 = Dark theme
uniform float uIsDark;
// Physical corner radius in pixels
uniform float uRadiusPx;

// Mandatory first sampler bound by Impeller to the live pixels behind the BackdropFilter.
uniform sampler2D uTexture;

out vec4 fragColor;

float sdRoundedBox(vec2 p, vec2 b, float r) {
  vec2 q = abs(p) - b + vec2(r);
  return min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - r;
}

vec4 sampleBg(vec2 uvTopDown) {
  vec2 uv = clamp(uvTopDown, vec2(0.002), vec2(0.998));
#ifdef IMPELLER_TARGET_OPENGLES
  uv.y = 1.0 - uv.y;
#endif
  return texture(uTexture, uv);
}

// Lightweight 9-tap circular optical frost blur
vec4 sampleFrosted(vec2 uv, vec2 pxStep) {
  vec4 acc = sampleBg(uv) * 0.24;
  acc += sampleBg(uv + vec2( 1.0,  0.0) * pxStep) * 0.11;
  acc += sampleBg(uv + vec2(-1.0,  0.0) * pxStep) * 0.11;
  acc += sampleBg(uv + vec2( 0.0,  1.0) * pxStep) * 0.11;
  acc += sampleBg(uv + vec2( 0.0, -1.0) * pxStep) * 0.11;
  acc += sampleBg(uv + vec2( 0.72,  0.72) * pxStep * 1.45) * 0.08;
  acc += sampleBg(uv + vec2(-0.72,  0.72) * pxStep * 1.45) * 0.08;
  acc += sampleBg(uv + vec2( 0.72, -0.72) * pxStep * 1.45) * 0.08;
  acc += sampleBg(uv + vec2(-0.72, -0.72) * pxStep * 1.45) * 0.08;
  return acc;
}

void main() {
  vec2 size = max(uSize, vec2(1.0));
  vec2 fragPx = FlutterFragCoord().xy;
  vec2 uv = fragPx / size;
  vec2 halfSize = size * 0.5;
  vec2 p = fragPx - halfSize;

  float r = min(uRadiusPx, min(halfSize.x, halfSize.y) - 0.5);
  float dist = sdRoundedBox(p, halfSize - vec2(1.0), r);

  // Analytical SDF gradient = outward surface normal of the rounded glass capsule
  vec2 eps = vec2(1.25, 0.0);
  vec2 grad = vec2(
    sdRoundedBox(p + eps.xy, halfSize - vec2(1.0), r) - sdRoundedBox(p - eps.xy, halfSize - vec2(1.0), r),
    sdRoundedBox(p + eps.yx, halfSize - vec2(1.0), r) - sdRoundedBox(p - eps.yx, halfSize - vec2(1.0), r)
  );
  vec2 normal = length(grad) > 0.0001 ? normalize(grad) : vec2(0.0, -1.0);

  if (uMode < 0.5) {
    // =========================================================================
    // MODE 0: Floating CoolApk / iOS 26 Liquid Glass Dock Capsule
    // Real SDF bezel refraction + soft optical frost + specular curved glass rim
    // =========================================================================
    float rimWidth = max(size.y * 0.24, 14.0);
    float edgeT = clamp(1.0 - (-dist / rimWidth), 0.0, 1.0);
    // Smooth convex bezel refraction curve
    float refractCurve = edgeT * edgeT * edgeT;
    vec2 bendOffset = -normal * (refractCurve * (size.y * 0.14)) / size;
    vec2 chromaSplit = -normal * (refractCurve * 2.2) / size;

    vec2 blurStep = vec2(max(size.y * 0.048, 3.0)) / size;
    vec2 baseUv = uv + bendOffset;

    // Chromatic RGB prism dispersion along the curved outer glass bezel
    float rCh = sampleFrosted(baseUv + chromaSplit, blurStep).r;
    float gCh = sampleFrosted(baseUv, blurStep).g;
    float bCh = sampleFrosted(baseUv - chromaSplit, blurStep).b;
    vec3 refracted = vec3(rCh, gCh, bCh);

    // Clean apple-like glass tint (subtle sapphire-porcelain in light, smoked obsidian in dark)
    vec3 tint = uIsDark > 0.5
      ? vec3(0.08, 0.11, 0.18)
      : vec3(0.97, 0.985, 1.0);
    float tintAlpha = uIsDark > 0.5 ? 0.36 : 0.44;
    vec3 col = mix(refracted, tint, tintAlpha);

    // Top-left curved specular highlight + bottom soft bounce rim
    float topLight = clamp(dot(-normal, normalize(vec2(-0.35, 1.0))), 0.0, 1.0);
    float botLight = clamp(dot(-normal, normalize(vec2(0.25, -1.0))), 0.0, 1.0);
    float rimBand = smoothstep(0.68, 0.98, edgeT);
    float specBoost = (uIsDark > 0.5 ? 0.34 : 0.68) * topLight + (uIsDark > 0.5 ? 0.12 : 0.26) * botLight;
    col += vec3(1.0) * rimBand * specBoost;

    // Subtle internal horizontal specular sheen across the upper 18% of the glass bar
    float topSheen = smoothstep(0.28, 0.0, uv.y) * (uIsDark > 0.5 ? 0.06 : 0.14);
    col += vec3(1.0) * topSheen;

    fragColor = vec4(clamp(col, 0.0, 1.0), 1.0);
  } else {
    // ===========================================================================
    // MODE 1: Crystal-Clear Transparent Refractive Water-Droplet Lens
    // Physically magnifies & bends the real tab icons + scrolling content beneath!
    // ===========================================================================
    float minDim = min(size.x, size.y);
    float depthIn = max(-dist, 0.0);
    float rimThick = max(minDim * (0.30 + uPress * 0.06), 12.0);
    float edge = clamp(1.0 - (depthIn / rimThick), 0.0, 1.0);
    float edgePow = edge * edge * edge;

    // 1. Convex spherical water-drop magnification in the crystal center:
    //    Pulls UVs gently toward the center so icons & cards behind appear magnified!
    vec2 centered = (uv - vec2(0.5)) * 2.0;
    float magStrength = 0.065 + uPress * 0.085 + uStretch * 0.03;
    vec2 magUv = uv - (centered * magStrength * (1.0 - edgePow * 0.65)) * vec2(0.65, 1.0);

    // 2. Strong curved meniscus edge compression (pulls exterior pixels sharply around the rim)
    float bendAmp = (0.19 + uPress * 0.12 + uStretch * 0.07) * minDim;
    vec2 edgeBend = -normal * (edgePow * bendAmp) / size;

    // 3. Interactive concentric water-ripple distortion when finger presses down!
    vec2 rippleOffset = vec2(0.0);
    if (uPress > 0.01) {
      float rNorm = length(centered * vec2(0.75, 1.0));
      float ring = sin((rNorm - uPress * 0.78) * 18.0) * exp(-abs(rNorm - uPress * 0.78) * 5.0);
      vec2 dir = rNorm > 0.001 ? normalize(centered) : vec2(0.0);
      rippleOffset = dir * (ring * uPress * 0.022);
    }

    vec2 refractedUv = magUv + edgeBend + rippleOffset;

    // 4. Vivid optical prism RGB chromatic dispersion along the curved water meniscus
    float dispPx = (1.6 + uPress * 2.4 + uStretch * 1.4) * (edge * edge);
    vec2 dispVec = -normal * dispPx / size;
    float cR = sampleBg(refractedUv + dispVec * 1.15).r;
    float cG = sampleBg(refractedUv).g;
    float cB = sampleBg(refractedUv - dispVec * 1.25).b;
    vec3 col = vec3(cR, cG, cB);

    // Boost clarity & micro-contrast inside the crystal water drop (pure water look, ZERO muddiness!)
    float brightnessLift = (uIsDark > 0.5 ? 0.04 : 0.03) + uPress * 0.04;
    col = col * (1.0 + brightnessLift) + vec3(brightnessLift * 0.45);

    // 5. Specular fresnel rim + curved top glossy crescent + bottom azure caustic focus
    float fresnel = smoothstep(0.55, 0.99, edge);
    float topSpec = clamp(dot(-normal, normalize(vec2(-0.28, 1.0))), 0.0, 1.0);
    float botCaustic = clamp(dot(-normal, normalize(vec2(0.18, -1.0))), 0.0, 1.0);

    // Glossy curved crescent highlight near upper water meniscus
    vec2 specCoord = vec2((uv.x - 0.5) * 1.55, (uv.y - 0.16) * 5.5);
    float crescent = exp(-dot(specCoord, specCoord) * 2.8) * smoothstep(0.32, 0.05, uv.y);

    // Crisp pure white fresnel border + subtle sapphire-cyan bottom internal caustic
    vec3 causticTint = uIsDark > 0.5 ? vec3(0.45, 0.78, 1.0) : vec3(0.30, 0.65, 1.0);
    col += vec3(1.0) * fresnel * ((uIsDark > 0.5 ? 0.46 : 0.68) * topSpec + 0.14 + uPress * 0.18);
    col += causticTint * fresnel * botCaustic * (0.28 + uPress * 0.24);
    col += vec3(1.0) * crescent * ((uIsDark > 0.5 ? 0.28 : 0.42) + uPress * 0.16);

    // Crisp outer edge hairline for liquid surface tension separation
    float hairline = smoothstep(-2.4, -0.4, dist);
    col = mix(col, vec3(1.0), hairline * (uIsDark > 0.5 ? 0.34 : 0.62));

    fragColor = vec4(clamp(col, 0.0, 1.0), 1.0);
  }
}
