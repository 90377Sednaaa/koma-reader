#version 460 core
#include <flutter/runtime_effect.glsl>

uniform vec2 uResolution;
uniform float uTime;
uniform vec4 uColorA;
uniform vec4 uColorB;

out vec4 fragColor;

vec3 hueRotate(vec3 c, float angle) {
  const vec3 k = vec3(0.57735027);
  float ca = cos(angle);
  return c * ca + cross(k, c) * sin(angle) + k * dot(k, c) * (1.0 - ca);
}

void main() {
  vec2 fragCoord = FlutterFragCoord().xy;
  vec2 vUv = fragCoord / uResolution;
  float mr = min(uResolution.x, uResolution.y);
  vec2 aspect = uResolution / mr;
  vec2 uv = (vUv * 2.0 - 1.0) * aspect * 0.8;

  float d = -uTime * 0.4;
  float a = 0.0;
  for (int i = 0; i < 8; i++) {
    float fi = float(i);
    a += cos(fi - d - a * uv.x * 1.2);
    d += sin(uv.y * fi + a);
  }
  d += uTime * 0.4;
  vec3 col = vec3(cos(uv * vec2(d, a)) * 0.6 + 0.4, cos(a + d) * 0.5 + 0.5);
  col = cos(col * cos(vec3(d, a, 2.5)) * 0.5 + 0.5);

  col = hueRotate(col, uTime * 0.2);
  float luma = dot(col, vec3(0.2126, 0.7152, 0.0722));
  col = mix(vec3(luma), col, 1.2);
  col = (col - 0.5) * 1.2 + 0.5;
  col = clamp(col, 0.0, 1.0);

  vec3 tinted = mix(uColorA.rgb * col, uColorB.rgb * col, sin(uTime * 0.3) * 0.5 + 0.5);
  fragColor = vec4(mix(col * 0.6, tinted, 0.6), 1.0);
}
