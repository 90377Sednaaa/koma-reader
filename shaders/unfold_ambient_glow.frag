#version 460 core
#include <flutter/runtime_effect.glsl>

uniform vec2 uResolution;
uniform float uTime;
uniform vec4 uColorPrimary;
uniform vec4 uColorSecondary;
uniform vec4 uColorAccent;
uniform float uIntensity;
uniform float uMotion;

out vec4 fragColor;

// Restrained top-right atmospheric corner wash inspired by Apple Music Replay.
// Keeps the left side pure deep canvas so "Unfold" and month tabs stay crisp,
// normalizes lobe color weights (never clipping to blown-out white), and uses
// seamless 2*PI periodic drift over an 18s loop.
void main() {
  vec2 uv = FlutterFragCoord().xy / uResolution;
  float aspect = uResolution.x / max(uResolution.y, 1.0);
  float m = max(uMotion, 0.0);

  // 2*PI / 18.0 = 0.34906585 rad/s: exact integer cycles per 18s loop.
  float p1 = uTime * 0.34906585;
  float p2 = p1 * 2.0;

  float cardBlend = clamp((m - 1.0) / 1.6, 0.0, 1.0);
  float spanX = mix(0.065, 0.24, cardBlend);
  float spanY = mix(0.055, 0.19, cardBlend);

  float driftX1 = sin(p1) * spanX;
  float driftY1 = cos(p1) * spanY;
  float driftX2 = cos(p1 + 1.2) * spanX * 1.1;
  float driftY2 = sin(p2 + 0.3) * spanY * 0.85;
  float driftX3 = sin(p2 + 0.7) * spanX * 0.65;
  float driftY3 = cos(p1 + 2.0) * spanY * 0.70;

  // Subtle radial breathing
  float breathe1 = 1.0 + 0.09 * sin(p1 + 0.4);
  float breathe2 = 1.0 + 0.10 * cos(p2 - 0.6);

  // Primary lobe: hugged tight to the right shoulder (like Replay's golden right glow)
  vec2 c1 = vec2(mix(0.98, 0.72, cardBlend) + driftX1,
                 mix(0.32, 0.34, cardBlend) + driftY1);
  vec2 d1 = (uv - c1) * vec2(aspect * 0.95, 1.12) / breathe1;
  float glow1 = exp(-dot(d1, d1) * mix(4.2, 2.2, cardBlend));

  // Secondary warm/deep lobe tucked high along the top-right edge
  vec2 c2 = vec2(mix(0.66, 0.34, cardBlend) - driftX2,
                 mix(0.04, 0.62, cardBlend) - driftY2);
  vec2 d2 = (uv - c2) * vec2(aspect * 0.90, 1.25) / breathe2;
  float glow2 = exp(-dot(d2, d2) * mix(5.2, 2.9, cardBlend));

  // Subtle accent rim right at the far upper-right edge
  vec2 c3 = vec2(1.02 + driftX3 * 0.5, 0.18 + driftY3);
  vec2 d3 = (uv - c3) * vec2(aspect * 1.05, 1.05);
  float glow3 = exp(-dot(d3, d3) * mix(5.8, 3.5, cardBlend));

  // Weighted chromatic blend (normalized so overlapping lobes stay rich &
  // saturated instead of adding past 1.0 into washed-out white).
  float w1 = glow1 * 1.05;
  float w2 = glow2 * 0.85;
  float w3 = glow3 * 0.55;
  float wSum = max(w1 + w2 + w3, 0.0001);
  vec3 color = (uColorPrimary.rgb * w1
              + uColorSecondary.rgb * w2
              + uColorAccent.rgb * w3) / wSum;
  // Deepen pastel highlights in ambient header mode so the corner wash stays
  // richly saturated like Apple Music Replay rather than chalky/milky white.
  color = mix(pow(max(color, vec3(0.0)), vec3(1.18)), color, cardBlend);

  // Tight corner falloff: left side stays pure dark canvas, bottom fades cleanly
  // before the hero statement so white & muted typography remain ultra-legible.
  float vMask = mix(
    smoothstep(0.96, 0.16, uv.y),
    smoothstep(1.0, 0.0, uv.y) * 0.75 + 0.25,
    cardBlend
  );
  float hMask = smoothstep(0.24, 0.90, uv.x);
  float mask = vMask * mix(hMask, mix(0.62, 1.0, hMask), cardBlend);

  float density = clamp(glow1 * 0.78 + glow2 * 0.58 + glow3 * 0.42, 0.0, 1.0);
  float alpha = clamp(density * mask * uIntensity, 0.0, 0.72);
  // Premultiplied alpha output for Flutter Impeller/Skia runtime shaders
  fragColor = vec4(color * alpha, alpha);
}
