#version 460 core
#include <flutter/runtime_effect.glsl>

uniform vec2 uResolution;
uniform float uTime;
uniform vec4 uColorA;
uniform vec4 uColorB;
uniform vec4 uColorC;

out vec4 fragColor;

void main() {
  vec2 vUv = FlutterFragCoord().xy / uResolution;
  float t = uTime * 0.5;
  float wave = sin(vUv.x * 4.0 + t) * 0.2 + cos(vUv.x * 2.0 - t * 0.7) * 0.15;
  float curtain = smoothstep(0.2, 0.75, vUv.y + wave) * smoothstep(1.0, 0.65, vUv.y + wave);
  vec3 colA = uColorA.rgb;
  vec3 colB = uColorB.rgb;
  vec3 colC = uColorC.rgb;
  vec3 c = mix(colA, colB, sin(vUv.x * 3.0 + t) * 0.5 + 0.5);
  c = mix(c, colC, cos(vUv.y * 3.0 - t) * 0.5 + 0.5);
  
  vec3 bg = vec3(0.02, 0.015, 0.035);
  vec3 finalColor = bg + c * curtain * 1.6;
  fragColor = vec4(finalColor, 1.0);
}
