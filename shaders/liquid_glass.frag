#include <flutter/runtime_effect.glsl>

// Auto-bound by Impeller to physical pixel dimensions of the localized droplet ClipRRect!
uniform vec2 uSize;
// 0.0..1.0 active press/slide/glide optical lens progress.
uniform float uPress;
// 0.0 = Light theme, 1.0 = Dark theme.
uniform float uIsDark;
// -1.0..1.0 smoothed horizontal velocity for dynamic specular tilt.
uniform float uVelocityX;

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

// Localized 120Hz single-pass 3D Snell's Law + Cauchy Dispersion Water-Droplet Shader.
// Scoped strictly to the droplet's own ~104dp × 82dp bounding box (4.2x fewer pixels!)
// and single-exit `main()` for 100% Windows Direct3D + Android Vulkan compatibility.
void main() {
  vec2 safeSize = max(uSize, vec2(2.0));
  vec2 coord = FlutterFragCoord().xy;
  vec2 halfSz = safeSize * 0.5;
  vec2 p = coord - halfSz;
  float r = min(halfSz.x, halfSz.y);
  float segHalf = max(halfSz.x - r, 0.0);

  vec2 dVec = p - vec2(clamp(p.x, -segHalf, segHalf), 0.0);
  float dist = length(dVec);
  float sd = dist - r;
  vec2 normal = dist > 0.001 ? (dVec / dist) : vec2(0.0, 0.0);

  float inside = smoothstep(1.2, -1.2, sd);
  vec4 finalOut = vec4(0.0);

  if (inside > 0.001) {
    float depth = max(-sd, 0.0);
    float press = clamp(uPress, 0.0, 1.0);
    float bezelW = r * 0.48;
    float bezelX = clamp(1.0 - depth / max(bezelW, 1.0), 0.0, 1.0);

    // 3D Spherical Dome Surface Normal -> Snell's Law inward meniscus bend
    float sinT = pow(bezelX, 1.42) * 0.88 * press;
    float cosT = sqrt(max(1.0 - sinT * sinT, 0.05));
    vec3 N = vec3(normal * sinT, cosT);
    vec3 I = vec3(0.0, 0.0, -1.0);

    float lensThick = r * (0.86 + 0.34 * press);
    float centerZoom = 0.11 * press * (1.0 - bezelX * 0.55);

    // Cauchy RGB Prismatic Dispersion along the curved meniscus rim
    vec3 tR = refract(I, N, 0.59);
    vec3 tG = refract(I, N, 0.65);
    vec3 tB = refract(I, N, 0.71);

    vec2 uvR = coord - p * centerZoom + (tR.xy / max(-tR.z, 0.20)) * lensThick;
    vec2 uvG = coord - p * centerZoom + (tG.xy / max(-tG.z, 0.20)) * lensThick;
    vec2 uvB = coord - p * centerZoom + (tB.xy / max(-tB.z, 0.20)) * lensThick;

    vec4 sR = sampleSafe(uvR);
    vec4 sG = sampleSafe(uvG);
    vec4 sB = sampleSafe(uvB);
    vec4 refrColor = vec4(sR.r, sG.g, sB.b, 1.0);

    // Luminous crystal clarity
    float crystalLift = (uIsDark > 0.5 ? 0.08 : 0.22) * (1.0 - bezelX * 0.45) * press;
    refrColor = overPremul(refrColor, vec3(1.0), crystalLift);

    // Delicate inner meniscus depth line
    float meniscusShade = smoothstep(0.55, 0.88, bezelX) * (1.0 - smoothstep(0.88, 1.0, bezelX));
    float shadeAlpha = meniscusShade * (uIsDark > 0.5 ? 0.14 : 0.045) * press;
    refrColor = overPremul(refrColor, vec3(0.08, 0.12, 0.20), shadeAlpha);

    // Soft curved top dome specular sheen
    float domeY = clamp((-p.y) / max(r, 1.0), 0.0, 1.0);
    float domeX = 1.0 - clamp(abs((p.x - uVelocityX * 12.0) / max(halfSz.x * 0.88, 1.0)), 0.0, 1.0);
    float topGloss = pow(domeY, 2.4) * smoothstep(0.0, 0.75, domeX) * (uIsDark > 0.5 ? 0.14 : 0.24) * press;
    refrColor = overPremul(refrColor, vec3(1.0), topGloss);

    // Crisp 45-degree Fresnel crystalline outer rim
    float rimBand = smoothstep(3.4, 0.0, depth);
    float lightAngle = 0.7854 + uVelocityX * 0.22;
    vec2 lightDir = vec2(cos(lightAngle), sin(lightAngle));
    float fresnel = 0.38 + 0.62 * pow(abs(dot(normal, lightDir)), 1.2);
    float rimAlpha = rimBand * fresnel * (uIsDark > 0.5 ? 0.58 : 0.94) * press;
    vec3 rimTint = uIsDark > 0.5 ? vec3(0.92, 0.97, 1.0) : vec3(1.0);
    refrColor = overPremul(refrColor, rimTint, rimAlpha);

    finalOut = refrColor * inside;
  }

  fragColor = finalOut;
}
