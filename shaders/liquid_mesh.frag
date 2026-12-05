#include <flutter/runtime_effect.glsl>

uniform vec2 uSize;
uniform float uIsDark;

out vec4 fragColor;

// Jorge Jimenez Interleaved Gradient Noise -> Triangular PDF [-1/255, +1/255]
// Completely eliminates 8-bit swapchain concentric gradient banding on Windows & Android!
float ign(vec2 p) {
  vec3 magic = vec3(0.06711056, 0.00583715, 52.9829189);
  return fract(magic.z * fract(dot(p, magic.xy)));
}

vec3 blendOver(vec3 dst, vec3 src, float a) {
  return mix(dst, src, clamp(a, 0.0, 1.0));
}

vec3 evalOrb(vec2 coord, vec2 center, float radius, vec3 innerCol, float innerA, vec3 midCol, float midA, vec3 dst) {
  float t = clamp(length(coord - center) / max(radius, 1.0), 0.0, 1.0);
  if (t >= 1.0) return dst;
  // Smooth C2 quintic-like falloff (zero derivative at center & outer edge -> zero Mach rings!)
  float wInner = pow(1.0 - smoothstep(0.0, 0.58, t), 1.6);
  float wMid = pow(1.0 - smoothstep(0.0, 1.0, t), 2.0) * (1.0 - wInner * 0.65);
  vec3 outCol = blendOver(dst, midCol, midA * wMid);
  outCol = blendOver(outCol, innerCol, innerA * wInner);
  return outCol;
}

void main() {
  vec2 coord = FlutterFragCoord().xy;
  vec2 sz = max(uSize, vec2(1.0));
  float maxSide = max(sz.x, sz.y);

  vec3 col;
  if (uIsDark > 0.5) {
    // Deep Dark Theme (#080D1A) + sapphire, cyan-teal, amethyst orbs
    col = vec3(0.03137, 0.05098, 0.10196);
    col = evalOrb(
      coord, vec2(sz.x * 0.15, sz.y * 0.12), maxSide * 0.78,
      vec3(0.44706, 0.65490, 1.00000), 0.28,
      vec3(0.10196, 0.22745, 0.56078), 0.14, col
    );
    col = evalOrb(
      coord, vec2(sz.x * 0.88, sz.y * 0.42), maxSide * 0.70,
      vec3(0.00000, 0.76078, 1.00000), 0.18,
      vec3(0.05098, 0.30588, 0.47843), 0.08, col
    );
    col = evalOrb(
      coord, vec2(sz.x * 0.22, sz.y * 0.84), maxSide * 0.74,
      vec3(0.54510, 0.36078, 0.96471), 0.20,
      vec3(0.50588, 0.54902, 0.97255), 0.08, col
    );
  } else {
    // Soft Light Theme (#EEF3FC) + glacier-blue, aqua-lavender, rose-pearl orbs
    col = vec3(0.93333, 0.95294, 0.98824);
    col = evalOrb(
      coord, vec2(sz.x * 0.12, sz.y * 0.08), maxSide * 0.82,
      vec3(0.18431, 0.41961, 1.00000), 0.21,
      vec3(0.57647, 0.77255, 0.99216), 0.14, col
    );
    col = evalOrb(
      coord, vec2(sz.x * 0.90, sz.y * 0.40), maxSide * 0.74,
      vec3(0.21961, 0.74118, 0.97255), 0.18,
      vec3(0.76863, 0.70980, 0.99216), 0.14, col
    );
    col = evalOrb(
      coord, vec2(sz.x * 0.18, sz.y * 0.86), maxSide * 0.78,
      vec3(0.99216, 0.64314, 0.68627), 0.17,
      vec3(0.64706, 0.70588, 0.98824), 0.12, col
    );
  }

  // Triangular PDF sub-LSB dither removes all 8-bit Mach bands seamlessly
  float dither = (ign(coord) + ign(coord + vec2(5.588238, 3.141592)) - 1.0) / 255.0;
  col = clamp(col + vec3(dither), 0.0, 1.0);
  fragColor = vec4(col, 1.0);
}
