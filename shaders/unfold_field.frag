#version 460 core
#include <flutter/runtime_effect.glsl>

// One program, four gradient field algorithms. uStyleA / uStyleB select the
// algorithm on each side of a transition and uMix dissolves between them, so a
// slide change swaps the *technique*, not just the palette.
uniform vec2 uResolution;
uniform float uTime;

uniform vec4 uA0;
uniform vec4 uB0;
uniform vec4 uC0;
uniform vec4 uD0;

uniform vec4 uA1;
uniform vec4 uB1;
uniform vec4 uC1;
uniform vec4 uD1;

uniform float uMix;
uniform float uMode;
uniform float uGrain;
uniform float uGain0;
uniform float uGain1;
uniform float uStyleA;
uniform float uStyleB;

out vec4 fragColor;

float hash21(vec2 p) {
  p = fract(p * vec2(123.34, 345.45));
  p += dot(p, p + 34.345);
  return fract(p.x * p.y);
}

float noise2(vec2 p) {
  vec2 i = floor(p);
  vec2 f = fract(p);
  f = f * f * (3.0 - 2.0 * f);
  float a = hash21(i);
  float b = hash21(i + vec2(1.0, 0.0));
  float c = hash21(i + vec2(0.0, 1.0));
  float d = hash21(i + vec2(1.0, 1.0));
  return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

float fbm(vec2 p) {
  float v = 0.0;
  float a = 0.5;
  for (int i = 0; i < 2; i++) {
    v += a * noise2(p);
    p = p * 2.07 + vec2(9.2, 3.7);
    a *= 0.5;
  }
  return v;
}

float blob(vec2 q, vec2 c, float k) {
  vec2 d = q - c;
  return exp(-k * dot(d, d));
}

// 0 - Mesh: four drifting gaussian colour blobs.
vec3 styleMesh(vec2 q, float t, vec3 a, vec3 b, vec3 c, vec3 d) {
  vec2 b1 = vec2(-0.58, 0.44) + 0.17 * vec2(sin(t * 0.9), cos(t * 0.73));
  vec2 b2 = vec2(0.66, 0.28) + 0.19 * vec2(cos(t * 0.67), sin(t * 0.83));
  vec2 b3 = vec2(-0.30, -0.62) + 0.15 * vec2(sin(t * 0.51), cos(t * 1.02));
  vec2 b4 = vec2(0.46, -0.50) + 0.16 * vec2(cos(t * 1.11), sin(t * 0.59));
  return a + b * blob(q, b1, 2.7) + c * blob(q, b2, 3.1) + d * blob(q, b3, 2.9)
      + b * blob(q, b4, 2.5) * 0.30;
}

// 1 - Silk: interfering sine folds with a noise-warped phase.
vec3 styleSilk(vec2 q, float t, vec3 a, vec3 b, vec3 c, vec3 d) {
  float n = noise2(q * 1.6 + vec2(t * 0.5, -t * 0.3));
  float f1 = sin(q.x * 5.0 + n * 6.0 + t * 0.7);
  float f2 = sin(q.y * 4.2 - n * 5.0 - t * 0.5);
  float fold = smoothstep(-0.15, 0.75, f1 * f2);
  vec3 col = mix(a * 0.55, b, fold);
  col = mix(col, c, 0.5 + 0.5 * f1);
  col += d * pow(max(f1 * f2, 0.0), 3.0) * 0.85;
  return col;
}

// 2 - Aurora: two travelling smoothstep wave bands.
vec3 styleAurora(vec2 q, float t, vec3 a, vec3 b, vec3 c, vec3 d) {
  float w1 = sin(q.x * 3.0 + sin(q.y * 2.2 + t * 0.6) * 1.6 + t * 0.4);
  float w2 = sin(q.x * 4.6 - t * 0.5 + q.y * 1.2);
  float band = smoothstep(0.10, 0.72, w1);
  float band2 = smoothstep(0.35, 0.90, w2);
  float curtain = (band * 0.85 + band2 * 0.38) * smoothstep(0.95, -0.30, q.y);
  return a * 0.32 + b * curtain * 1.45 + c * pow(curtain, 2.0) * 1.05 + d * 0.10;
}

// 3 - Ink: heavy domain warp through a four-stop ramp.
vec3 styleInk(vec2 q, float t, vec3 a, vec3 b, vec3 c, vec3 d) {
  vec2 w = vec2(
      noise2(q * 1.1 + vec2(t * 0.3, 0.0)),
      noise2(q * 1.1 + vec2(5.2, 1.3) - vec2(0.0, t * 0.25))) - 0.5;
  vec2 pp = q + w * 1.9;
  float s = dot(pp, vec2(0.8, 0.6)) + 0.5
      + 0.18 * sin(pp.x * 5.0 + pp.y * 3.0 + t * 0.3);
  s = smoothstep(0.12, 0.88, clamp(s, 0.0, 1.0));
  vec3 col;
  if (s < 0.33) {
    col = mix(a, b, s / 0.33);
  } else if (s < 0.66) {
    col = mix(b, c, (s - 0.33) / 0.33);
  } else {
    col = mix(c, d, (s - 0.66) / 0.34);
  }
  col *= 0.68 + 0.62 * noise2(pp * 4.0);
  return col;
}

vec3 field(float st, vec2 q, float t, vec3 a, vec3 b, vec3 c, vec3 d) {
  if (st < 0.5) return styleMesh(q, t, a, b, c, d);
  if (st < 1.5) return styleSilk(q, t, a, b, c, d);
  if (st < 2.5) return styleAurora(q, t, a, b, c, d);
  return styleInk(q, t, a, b, c, d);
}

void main() {
  vec2 uv = FlutterFragCoord().xy / uResolution;
  float aspect = uResolution.x / uResolution.y;
  vec2 p = (uv - 0.5) * vec2(aspect, 1.0);

  float t = uTime * 0.16;
  vec2 w = vec2(
      fbm(p * 1.15 + vec2(t * 0.55, -t * 0.38)),
      fbm(p * 1.15 + vec2(4.7, 1.9) + vec2(-t * 0.42, t * 0.51))) - 0.5;
  vec2 q = p + w * 0.62;

  // Short-circuit resting slides so we skip half the fragment ALU when uMix
  // is fully settled on style A or style B.
  vec3 col;
  if (uMix <= 0.001) {
    col = field(uStyleA, q, t, uA0.rgb, uB0.rgb, uC0.rgb, uD0.rgb) * uGain0;
  } else if (uMix >= 0.999) {
    col = field(uStyleB, q, t, uA1.rgb, uB1.rgb, uC1.rgb, uD1.rgb) * uGain1;
  } else {
    vec3 c0 = field(uStyleA, q, t, uA0.rgb, uB0.rgb, uC0.rgb, uD0.rgb) * uGain0;
    vec3 c1 = field(uStyleB, q, t, uA1.rgb, uB1.rgb, uC1.rgb, uD1.rgb) * uGain1;
    float m = uMix;
    if (uMode > 0.5 && uMode < 1.5) {
      float n = fbm(q * 2.4 + vec2(1.3, t * 0.3));
      m = smoothstep(0.0, 1.0, (uMix * 1.5 - 0.25) - n + 0.55);
    } else if (uMode > 1.5 && uMode < 2.5) {
      float dd = length(p) / 1.2;
      m = 1.0 - smoothstep(uMix * 1.35 - 0.18, uMix * 1.35 + 0.18, dd);
    }
    col = mix(c0, c1, clamp(m, 0.0, 1.0));
  }
  col *= 1.0 - 0.26 * dot(p, p);

  float g = hash21(FlutterFragCoord().xy + floor(uTime * 20.0) * 7.13) - 0.5;
  col += g * 0.030 * uGrain;

  fragColor = vec4(clamp(col, 0.0, 1.0), 1.0);
}
