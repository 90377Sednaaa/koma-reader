#version 460 core
#include <flutter/runtime_effect.glsl>

uniform vec2 uResolution;
uniform float uTime;
uniform vec4 uColorA;
uniform vec4 uColorB;
uniform vec4 uColorC;
uniform vec4 uColorD;

out vec4 fragColor;

vec2 hash2(vec2 p) {
  vec3 q = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
  q += dot(q, q.yzx + 33.33);
  return fract((q.xx + q.yz) * q.zy) * 2.0 - 1.0;
}

float noise(vec2 p) {
  vec2 i = floor(p);
  vec2 f = fract(p);
  vec2 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
  float a = dot(hash2(i), f);
  float b = dot(hash2(i + vec2(1.0, 0.0)), f - vec2(1.0, 0.0));
  float c = dot(hash2(i + vec2(0.0, 1.0)), f - vec2(0.0, 1.0));
  float d = dot(hash2(i + vec2(1.0, 1.0)), f - vec2(1.0, 1.0));
  return 0.5 + 0.5 * mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

vec2 drift(vec2 p, float t) {
  vec2 w1 = vec2(
    noise(p * 0.85 + vec2(t * 0.11, t * 0.07)),
    noise(p * 0.85 + vec2(4.1, 1.7) - vec2(t * 0.08, t * 0.12))
  );
  vec2 w2 = vec2(
    noise(p * 1.55 + w1 * 1.8 + vec2(1.3, 7.1) + t * 0.05),
    noise(p * 1.55 + w1 * 1.8 + vec2(6.4, 2.2) - t * 0.06)
  );
  return (w1 - 0.5) * 1.1 + (w2 - 0.5) * 0.55;
}

float hash(vec2 p) {
  vec3 q = fract(vec3(p.xyx) * 0.1031);
  q += dot(q, q.yzx + 33.33);
  return fract((q.x + q.y) * q.z);
}

void main() {
  vec2 fragCoord = FlutterFragCoord().xy;
  vec2 vUv = fragCoord / uResolution;
  float aspect = uResolution.x / uResolution.y;
  vec2 p = (vUv - 0.5) * vec2(aspect, 1.0);

  // Flow drift & warp
  vec2 w = p + drift(p * 1.2, uTime * 0.35) * 0.65;
  float s = clamp(dot(w, vec2(0.7, 0.7)) + 0.5, 0.0, 1.0);

  // 4-stop color ramp
  vec3 col;
  if (s < 0.33) {
    col = mix(uColorA.rgb, uColorB.rgb, s / 0.33);
  } else if (s < 0.66) {
    col = mix(uColorB.rgb, uColorC.rgb, (s - 0.33) / 0.33);
  } else {
    col = mix(uColorC.rgb, uColorD.rgb, (s - 0.66) / 0.34);
  }

  // Silk normal lighting
  float diff = sin(s * 3.14159) * 0.14;
  col += diff;

  // Composite film grain
  float frame = mod(uTime * 24.0, 97.0);
  vec2 pixel = fragCoord + frame * vec2(17.0, 59.0);
  float grain = (hash(pixel) + hash(pixel + 7.13) - 1.0);
  float luma = dot(col, vec3(0.2126, 0.7152, 0.0722));
  col += grain * 0.06 * (0.45 + 2.2 * luma * (1.0 - luma));

  fragColor = vec4(clamp(col, 0.0, 1.0), 1.0);
}
