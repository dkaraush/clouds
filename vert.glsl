#version 300 es

uniform int u_face;
uniform vec3 u_size;
uniform vec3 u_camera;

uniform mat4 u_proj;
uniform mat4 u_view;

out vec3 v_pos;

#define FACE_LEFT  0
#define FACE_RIGHT 1
#define FACE_DOWN  2
#define FACE_UP    3
#define FACE_BACK  4
#define FACE_FRONT 5

void main() {
  vec2 quad_pos = 0.5 - vec2(gl_VertexID % 2, gl_VertexID / 2);

  vec4 pos;
  if (u_face == FACE_LEFT) {
    pos = vec4(0.5, quad_pos.xy, 1.0);
  } else if (u_face == FACE_RIGHT) {
    pos = vec4(-0.5, quad_pos.yx, 1.0);
  } else if (u_face == FACE_DOWN) {
    pos = vec4(quad_pos.x, -0.5, quad_pos.y, 1.0);
  } else if (u_face == FACE_UP) {
    pos = vec4(quad_pos.y, 0.5, quad_pos.x, 1.0);
  } else if (u_face == FACE_BACK) {
    pos = vec4(quad_pos.yx, -0.5, 1.0);
  } else if (u_face == FACE_FRONT) {
    pos = vec4(quad_pos.xy, 0.5, 1.0);
  }
  pos.xyz *= u_size;
  // pos.xz += u_camera.xz;
  
  gl_Position = u_proj * u_view * pos;
  v_pos = pos.xyz;
}