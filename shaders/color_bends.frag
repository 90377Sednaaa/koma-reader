#version 460 core
#include <flutter/runtime_effect.glsl>

uniform vec2 uResolution;
uniform float uTime;
uniform vec4 uColor1;
uniform vec4 uColor2;
uniform vec4 uColor3;

out vec4 fragColor;

void main() {
  vec2 vUv = FlutterFragCoord().xy / uResolution;
  vec2 p = (vUv * 2.0 - 1.0) * vec2(uResolution.x / uResolution.y, 1.0);
  float t = uTime * 0.4;
  vec2 q = p;
  for (int i = 0; i < 4; i++) {
    q += vec2(sin(q.y * 2.0 + t), cos(q.x * 2.0 - t * 0.8)) * 0.35;
  }
  float m = length(q);
  vec3 c = mix(uColor1.rgb, uColor2.rgb, sin(m * 3.0 + t) * 0.5 + 0.5);
  c = mix(c, uColor3.rgb, cos(q.x * 2.0 - t) * 0.5 + 0.5);
  vec3 bg = vec3(0.02, 0.02, 0.03);
  fragColor = vec4(bg + c * 0.65, 1.0);
}
