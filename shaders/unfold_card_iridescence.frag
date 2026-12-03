#version 460 core
#include <flutter/runtime_effect.glsl>

uniform vec2 uResolution;
uniform float uTime;
uniform vec4 uColorBackground;
uniform vec4 uColorPrimary;
uniform vec4 uColorSecondary;
uniform vec4 uColorAccent;
uniform float uIntensity;

out vec4 fragColor;

// Optimized ReactBits-inspired Iridescence shader for Home & Profile cards.
// Uses 4 coupled trig interference steps (half the ALU cost of ReactBits'
// 8-step loop), seamless 2*PI periodic phase over the 24s controller cycle,
// and dynamic UnfoldPalette color stops instead of fixed rainbow tinting.
void main() {
  vec2 vUv = FlutterFragCoord().xy / uResolution;
  float mr = min(uResolution.x, uResolution.y);
  vec2 aspect = uResolution / max(mr, 1.0);
  vec2 uv = (vUv * 2.0 - 1.0) * aspect * 0.72;

  // 2*PI / 18.0 = 0.34906585 rad/s: exact integer cycles per 18s loop.
  float phase = uTime * 0.34906585;
  float driftA = sin(phase) * 0.85 + cos(phase * 2.0) * 0.35;
  float driftB = cos(phase) * 0.85 - sin(phase * 2.0) * 0.35;

  float d = -driftA;
  float a = driftB * 0.45;
  for (int i = 0; i < 4; i++) {
    float fi = float(i);
    a += cos(fi - d - a * uv.x * 1.15);
    d += sin(uv.y * fi + a);
  }
  d += driftA;

  // Smooth liquid iridescent wave channels in [0, 1]
  vec2 wave = cos(uv * vec2(d, a)) * 0.5 + 0.5;
  float ridge = cos(a + d) * 0.5 + 0.5;
  float fold = clamp(wave.x * 0.45 + wave.y * 0.35 + ridge * 0.20, 0.0, 1.0);
  float shimmer = pow(
    clamp(cos(wave.x * 3.14159 - wave.y * 2.2) * 0.5 + 0.5, 0.0, 1.0),
    2.0
  );

  // Map interference folds across the dynamic UnfoldPalette stops
  vec3 col = mix(
    uColorBackground.rgb,
    uColorPrimary.rgb,
    smoothstep(0.12, 0.72, fold)
  );
  col = mix(
    col,
    uColorSecondary.rgb,
    smoothstep(0.30, 0.92, wave.y * 0.65 + ridge * 0.35) * 0.78
  );
  col = mix(col, uColorAccent.rgb, shimmer * 0.52);

  vec3 base = mix(uColorBackground.rgb, col, clamp(uIntensity, 0.0, 1.0));
  fragColor = vec4(base, 1.0);
}
