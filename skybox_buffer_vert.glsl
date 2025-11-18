#version 300 es

out vec2 v_uv;

void main() {
  vec2 quad_pos = vec2(gl_VertexID % 2, gl_VertexID / 2);
  gl_Position = vec4((quad_pos - 0.5) * 2.0, 0.0, 1.0);
  v_uv = quad_pos;
}