#include <flutter/runtime_effect.glsl>

// Auto-bound by Impeller to physical pixel dimensions of the filtered region.
uniform vec2 uSize;
// Normalized droplet center (0..1, 0..1) within uSize.
uniform vec2 uDropCenterNorm;
// Normalized droplet half-size (0..0.5, 0..0.5) within uSize.
uniform vec2 uDropHalfSizeNorm;
// 0.0..1.0 active press/slide/glide optical lens progress.
uniform float uPress;
// 0.0 = Light theme, 1.0 = Dark theme.
uniform float uIsDark;
// -1.0..1.0 smoothed horizontal velocity for dynamic specular tilt.
uniform float uVelocityX;
// 0.0 = Protruding Water-Droplet Backdrop Lens (BackdropFilter over page + dock)
// 1.0 = Water-Droplet Accent Icon Magnification & Meniscus Lens (ImageFiltered)
// 2.0 = 64dp Floating Dock Curved-Rim Liquid Glass (BackdropFilter on dock)
uniform float uMode;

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

// Single-exit `main()` (zero early `return;`) for 100% Windows Direct3D/ANGLE HLSL compatibility!
void main() {
  vec2 safeSize = max(uSize, vec2(1.0));
  vec2 coord = FlutterFragCoord().xy;
  vec4 finalOut = vec4(0.0);

  if (uMode > 1.5) {
    // =======================================================================
    // MODE 2.0: 64dp Floating Dock Curved-Rim Liquid Glass
    // =======================================================================
    vec2 halfSz = safeSize * 0.5;
    vec2 p = coord - halfSz;
    float r = min(halfSz.x, halfSz.y);
    float segHalf = max(halfSz.x - r, 0.0);

    vec2 dVec = p - vec2(clamp(p.x, -segHalf, segHalf), 0.0);
    float dist = length(dVec);
    float sd = dist - r;
    vec2 normal = dist > 0.001 ? (dVec / dist) : vec2(0.0, 0.0);

    float inside = smoothstep(1.0, -1.0, sd);
    if (inside > 0.001) {
      float depth = max(-sd, 0.0);
      float bezelW = r * 0.34;
      float bezelX = clamp(1.0 - depth / max(bezelW, 1.0), 0.0, 1.0);

      vec4 col;
      if (bezelX > 0.008) {
        float sinT = pow(bezelX, 1.65) * 0.85;
        float cosT = sqrt(max(1.0 - sinT * sinT, 0.06));
        vec3 N = vec3(normal * sinT, cosT);
        vec3 I = vec3(0.0, 0.0, -1.0);
        float dockThick = r * 0.78;

        vec3 tR = refract(I, N, 0.63);
        vec3 tG = refract(I, N, 0.67);
        vec3 tB = refract(I, N, 0.71);

        vec4 sR = sampleSafe(coord + (tR.xy / max(-tR.z, 0.22)) * dockThick);
        vec4 sG = sampleSafe(coord + (tG.xy / max(-tG.z, 0.22)) * dockThick);
        vec4 sB = sampleSafe(coord + (tB.xy / max(-tB.z, 0.22)) * dockThick);
        col = vec4(sR.r, sG.g, sB.b, 1.0);
      } else {
        col = vec4(sampleSafe(coord).rgb, 1.0);
      }

      if (uIsDark > 0.5) {
        col = overPremul(col, vec3(0.07, 0.10, 0.17), mix(0.56, 0.28, bezelX));
      } else {
        col = overPremul(col, vec3(0.985, 0.992, 1.0), mix(0.66, 0.32, bezelX));
      }

      float rimBand = smoothstep(3.2, 0.0, depth);
      float fresnel = 0.45 + 0.55 * abs(dot(normal, vec2(0.7071, 0.7071)));
      float rimA = rimBand * fresnel * (uIsDark > 0.5 ? 0.36 : 0.88);
      col = overPremul(col, vec3(1.0), rimA);

      finalOut = col * inside;
    }
  } else {
    // =======================================================================
    // Shared Capsule SDF for Protruding Active Water-Droplet (Modes 0.0 & 1.0)
    // =======================================================================
    vec2 dropCenter = uDropCenterNorm * safeSize;
    vec2 dropHalfSize = max(uDropHalfSizeNorm * safeSize, vec2(6.0));
    vec2 p = coord - dropCenter;
    float r = min(dropHalfSize.x, dropHalfSize.y);
    float segHalf = max(dropHalfSize.x - r, 0.0);

    vec2 dVec = p - vec2(clamp(p.x, -segHalf, segHalf), 0.0);
    float dist = length(dVec);
    float sd = dist - r;
    vec2 normal = dist > 0.001 ? (dVec / dist) : vec2(0.0, 0.0);

    float inside = smoothstep(1.25, -1.25, sd);
    if (inside > 0.001) {
      float depth = max(-sd, 0.0);
      float press = clamp(uPress, 0.0, 1.0);

      if (uMode > 0.5) {
        // ===================================================================
        // MODE 1.0: Accent Icon+Label Convex Magnification & Meniscus Lens
        // ===================================================================
        float bezelW = r * 0.44;
        float bezelX = clamp(1.0 - depth / max(bezelW, 1.0), 0.0, 1.0);

        float centerZoom = 0.175 * press;
        float bendMag = pow(bezelX, 1.75) * (r * 0.30) * press;
        vec2 baseCoord = coord - p * centerZoom - normal * bendMag;

        vec2 disp = -normal * (bendMag * 0.24);
        vec4 iconCol;
        if (length(disp) > 0.18) {
          vec4 sR = sampleSafe(baseCoord + disp);
          vec4 sG = sampleSafe(baseCoord);
          vec4 sB = sampleSafe(baseCoord - disp);
          float outA = max(sG.a, max(sR.a, sB.a));
          iconCol = vec4(min(vec3(sR.r, sG.g, sB.b), vec3(outA)), outA);
        } else {
          iconCol = sampleSafe(baseCoord);
        }

        if (iconCol.a < 0.015) {
          iconCol = vec4(0.0);
        }
        finalOut = iconCol * inside;
      } else {
        // ===================================================================
        // MODE 0.0: Protruding 3D Water-Droplet Backdrop Lens (Snell + Cauchy)
        // ===================================================================
        float bezelW = r * 0.48;
        float bezelX = clamp(1.0 - depth / max(bezelW, 1.0), 0.0, 1.0);

        float sinT = pow(bezelX, 1.42) * 0.88 * press;
        float cosT = sqrt(max(1.0 - sinT * sinT, 0.05));
        vec3 N = vec3(normal * sinT, cosT);
        vec3 I = vec3(0.0, 0.0, -1.0);

        float lensThick = r * (0.88 + 0.34 * press);
        float centerZoom = 0.11 * press * (1.0 - bezelX * 0.55);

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

        float crystalLift = (uIsDark > 0.5 ? 0.08 : 0.22) * (1.0 - bezelX * 0.45) * press;
        refrColor = overPremul(refrColor, vec3(1.0), crystalLift);

        float meniscusShade = smoothstep(0.55, 0.88, bezelX) * (1.0 - smoothstep(0.88, 1.0, bezelX));
        float shadeAlpha = meniscusShade * (uIsDark > 0.5 ? 0.14 : 0.045) * press;
        refrColor = overPremul(refrColor, vec3(0.08, 0.12, 0.20), shadeAlpha);

        float domeY = clamp((-p.y) / max(r, 1.0), 0.0, 1.0);
        float domeX = 1.0 - clamp(abs((p.x - uVelocityX * 12.0) / max(dropHalfSize.x * 0.88, 1.0)), 0.0, 1.0);
        float topGloss = pow(domeY, 2.4) * smoothstep(0.0, 0.75, domeX) * (uIsDark > 0.5 ? 0.14 : 0.24) * press;
        refrColor = overPremul(refrColor, vec3(1.0), topGloss);

        float rimBand = smoothstep(3.4, 0.0, depth);
        float lightAngle = 0.7854 + uVelocityX * 0.22;
        vec2 lightDir = vec2(cos(lightAngle), sin(lightAngle));
        float fresnel = 0.38 + 0.62 * pow(abs(dot(normal, lightDir)), 1.2);
        float rimAlpha = rimBand * fresnel * (uIsDark > 0.5 ? 0.58 : 0.94) * press;
        vec3 rimTint = uIsDark > 0.5 ? vec3(0.92, 0.97, 1.0) : vec3(1.0);
        refrColor = overPremul(refrColor, rimTint, rimAlpha);

        finalOut = refrColor * inside;
      }
    }
  }

  fragColor = finalOut;
}
