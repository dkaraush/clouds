#version 300 es

precision highp float;

uniform vec3 u_camera;
uniform vec3 u_size;
uniform float u_time;
uniform vec2 u_resolution;
uniform vec2 u_fog_distance;

in vec3 v_pos;

out vec4 fragColor;

uniform vec3 wind_vector;
uniform float wind_uplift;

uniform highp sampler3D base_texture;
uniform highp sampler3D detail_texture;
uniform highp sampler3D volume_texture;
uniform sampler2D buffer_sky;

uniform vec3 sun_light_direction;
uniform float sun_light_energy;
uniform vec3 sun_light_color;

uniform float base_height;
uniform float base_scale;
uniform float base_squeeze;

uniform float detail_scale;
uniform float detail_amount;
uniform float detail_dist;

uniform float volume_scale;
uniform float volume_density_low;
uniform float volume_density_high;

uniform float render_normal_offset;
uniform float render_normal_blur;
uniform float render_ao_amount;
uniform float render_hg_base;
uniform float render_hg_amount;
uniform float render_hg_mask;
uniform float render_hg_color_saturation;
uniform float render_hg_color_power;
uniform float render_sky_color_saturation;

uniform float render_direct_shadow_ramp_dist;
uniform float render_direct_shadow_jitter;
uniform float render_short_shadow_amount;
uniform float render_short_shadow_dist;

uniform float render_smooth_shadow_offset;
uniform float render_smooth_shadow_bias;
uniform float render_smooth_shadow_amount;

float pow2(float x){
  return x*x;
}

float pow3(float x){
  return x*x*x;
}

float pow4(float x){
  return pow2(pow2(x));
}

float hash13(vec3 p3) {
	p3  = fract(p3 * .1031);
	p3 += dot(p3, p3.zyx + 31.32);
	return fract((p3.x + p3.y) * p3.z);
}

float hash14(vec4 p4) {
	p4 = fract(p4  * vec4(.1031, .1030, .0973, .1099));
	p4 += dot(p4, p4.wzxy+33.33);
	return fract((p4.x + p4.y) * (p4.z + p4.w));
}

vec3 hash33(vec3 p3) {
	p3 = fract(p3 * vec3(.1031, .1030, .0973));
	p3 += dot(p3, p3.yxz+33.33);
	return fract((p3.xxy + p3.yxx)*p3.zyx);
}
float linearstepc(float a, float b, float value) {
	return clamp((value - a) / (b-a),0.0,1.0);
}
vec3 saturation(vec3 rgb, float adjustment) {
	const vec3 v = vec3(0.2125, 0.7154, 0.0721);
	vec3 intensity = vec3(dot(rgb, v));
	return mix(intensity, rgb, adjustment);
}

float lum(vec3 rgb) {
	const vec3 w = vec3(0.2125, 0.7154, 0.0721);
	return dot(rgb, w);
}

vec4 get_transform() {
	vec4 transform = vec4(0.0, base_height, 0.0, base_scale);
	transform.xz += vec2(u_time * wind_vector.x, u_time * wind_vector.y);
	return transform;
}
float get_base(in vec4 r_ori, in vec4 r_dir, in vec4 transform) {
	// Ray Position With Added Offset
	vec3 r_pos = (r_ori.xyz - transform.xyz) + (r_dir.xyz * r_dir.w);
	r_pos *= vec3(base_squeeze, 1.0, base_squeeze);
	// Avoid Bleeding From Upper and Lower Texture Tile
	//r_pos.y = clamp(r_pos.y, -0.5 * transform.w, 0.5 * transform.w);
	float clamp_height = clamp( (0.5 * transform.w - abs(r_pos.y)), -1000.0, 0.0);
	// Get Current Signed Distance At Position (Add Scaling)
	//return texture(base_texture, (r_pos.xyz / transform.w + vec3(0.5, 0.5, 0.5) ) ) * transform.w - clamp_height;
	float dist = texture(base_texture, (r_pos.xyz / transform.w + vec3(0.5, 0.5, 0.5) ) ).z * transform.w - clamp_height;
	return dist;
}

float get_detail(in vec4 r_ori, in vec4 r_dir, in vec4 transform) {
	// Ray Position With Added Offset
	vec3 detail_transform = transform.xyz;
	detail_transform.y += wind_uplift * r_ori.w;
	vec3 r_pos = (r_ori.xyz - detail_transform) + (r_dir.xyz * r_dir.w);
	// Get Current Signed Distance At Position (Add Scaling)E
	return texture(detail_texture, (r_pos.xyz / transform.w ) ).x * transform.w;
}

float get_volume(in vec4 r_ori, in vec4 r_dir, in vec4 transform) {
	// Ray Position With Added Offset
	vec3 volume_transform = transform.xyz;
	volume_transform.y += wind_uplift * r_ori.w * 2.0;
	vec3 r_pos = (r_ori.xyz - volume_transform) + (r_dir.xyz * r_dir.w);
	// Get Current Volume Texture At Position (Add Scaling)
	return texture(volume_texture, r_pos.xyz / transform.w ).x;
}

#define PI 3.14159
vec2 dir_to_skybox_uv(vec3 dir) {
	vec2 uv = vec2(atan(dir.x, -dir.z), acos(dir.y));
	if (uv.x < 0.0) {
		uv.x += PI * 2.0;
	}
	return (uv / vec2(PI * 2.0, PI));
}

vec3 skybox_uv_to_dir(vec2 uv) {
	uv = (uv - 0.5) * vec2(-2.0, -1.0) * PI;
	vec3 r_dir = normalize( vec3( sin(uv.x), tan(uv.y), cos(uv.x) ) * cos(uv.y) );
	return r_dir;
}

float henyey_greenstein(float cos_theta, float g) {
	const float k = 0.0795774715459;
	return k * (1.0 - g * g) / (pow(1.0 + g * g - 2.0 * g * cos_theta, 1.5));
}

float cos_theta(vec3 r_dir, vec3 light_dir) {
	return dot(r_dir, light_dir);
}

#define CAMERA_CLIP 20000.0
#define R_STEP_MAX 200
#define R_DIST_MIN 1.0
#define R_DIST_MAX 40000.0
#define R_DIST_START_OFFSET 16.0
#define V_STEP_SIZE 10.0
#define V_STEP_SIZE_DIST_MULTIPLIER 10.0
#define L_STEP_MAX 15.0
#define L_STEP_MIN 2.0
#define L_STEP_MIN_DIST 40000.0


void raymarch_cloud(in vec4 r_ori, in vec4 r_dir, in vec4 transform, inout vec3 cloud_out) {
		// Buffer Vars
		float density = 0.0;
		float ao = 1.0;
		// Screen Noise
		float noise = hash14(vec4(r_dir.xyz * 1000.0, r_ori.w)) - 0.5;
		// Calculate Back Distance of BBox
		float r_back_height = max( abs(r_ori.y - base_height) + base_scale * 0.5, 0.0);
		float r_dist_back = r_back_height / abs(r_dir.y);
		// Start Distance
		float dist_ori = r_dir.w;
		
		// Inside Clip
		for(int r_step = 0; r_step < R_STEP_MAX; r_step++) {
			float dist = get_base(r_ori, vec4(r_dir.xyz, dist_ori), transform);
			
			if(dist <= detail_dist) {
				dist = mix(dist, get_detail(r_ori, vec4(r_dir.xyz, dist_ori), vec4(transform.xyz, detail_scale) ), detail_amount );
			}
			
			// Cloud SDF Shape Min Reached
			if(dist <= R_DIST_MIN) {
				// Volume March Stop Condition
				bool v_stop = false;
				
				// Volume Marching
				while(v_stop == false) {
					// Get Dist From SDF Texture To Calculate Density
					float v_dist = get_base(r_ori, vec4(r_dir.xyz, dist_ori), transform);
					v_dist = mix(v_dist, get_detail(r_ori, vec4(r_dir.xyz, dist_ori), vec4(transform.xyz, detail_scale) ), detail_amount );
					// Leave While-Loop When Not Inside Cloud Volume Shape (SDF < 0.0)
					if(v_dist > R_DIST_MIN) {
						v_stop = true;
					}
					// Inside Cloud Density
					float v_density = max(-v_dist, 0.0);
					// Adding Complexity as AO
					ao *= (1.0 - v_density * render_ao_amount * 0.001);
					// Current Density Of Volume
					float v_tex_density = linearstepc( volume_density_low, volume_density_high, get_volume(r_ori, vec4(r_dir.xyz, dist_ori), vec4(transform.xyz, volume_scale) ) * v_density );
					// Volume Step Size Adding To Distance To Origin
					float dist_step_size = 1.0 + (dist_ori / R_DIST_MAX) * V_STEP_SIZE_DIST_MULTIPLIER;
					// Add Current Density To Density Buffer (Use Hash for Correct Sorting)
					//density += v_tex_density;
					density += step( hash13( vec3(r_ori.xyz + r_dir.xyz * dist_ori) ), v_tex_density); // Noise For Pixel Perfect Mask
					// Add Raymarched Distance To Distance To Origin
					dist_ori += (V_STEP_SIZE + noise * V_STEP_SIZE) * dist_step_size;
					//dist_ori += V_STEP_SIZE * dist_step_size;
					
					if(density >= 1.0 || dist_ori > R_DIST_MAX) {
						if(density >= 1.0) {
							// Inside Clip ( Cloud SDF + Cloud Volume )
							cloud_out = vec3(ao, dist_ori, 1.0);
						}
						else {
							cloud_out = vec3(ao, R_DIST_MAX, density);
						}
						return;
					}
				}
			}
			else {
				dist_ori += dist;
			}
			
			if( dist_ori > R_DIST_MAX || dist_ori > r_dist_back ) {
				// Inside Clip (When Going Outside of BBox Or Further Than Max Ray-Dist)
				cloud_out = vec3(ao, R_DIST_MAX, density);
				return;
			}
		}
	
		// Inside Clip (Max Ray-Steps Is Reached)
		cloud_out = vec3(ao, dist_ori, density);
		return;
}

void lightmarch_cloud(in vec4 r_ori, in vec4 r_dir, in vec4 transform, inout vec3 color_out ) {
	float ao = color_out.x;
	float dist_ori = color_out.y;
	// Get World Position Based On Distance
	vec3 world_pos = r_ori.xyz + r_dir.xyz * dist_ori;
	// Cos-Theta Used for Scattering
	float cos_theta = cos_theta(r_dir.xyz, sun_light_direction);
	// Cloud Density At World Position
	float density = get_base(r_ori, vec4(r_dir.xyz, dist_ori), transform);
	density = mix(density, get_detail(r_ori, vec4(r_dir.xyz, dist_ori), vec4(transform.xyz, detail_scale) ), detail_amount );
	// Cloud Density At Normal Offset (No Detail Pass)
	float density_offset_forward = get_base(vec4(world_pos, r_ori.w), vec4(vec3(0.0, 0.0, render_normal_offset), render_normal_offset), transform);
	float density_offset_up = get_base(vec4(world_pos, r_ori.w), vec4(vec3(0.0, render_normal_offset, 0.0), render_normal_offset), transform);
	float density_offset_right = get_base(vec4(world_pos, r_ori.w), vec4(vec3(render_normal_offset, 0.0, 0.0), render_normal_offset), transform);
	// Cloud Normal
	vec3 normal;
	normal.x = (density_offset_right - density);
	normal.y = (density_offset_up - density);
	normal.z = (density_offset_forward - density);
	normal /= render_normal_offset;
	normal = normalize(normal);
	// Cloud Density At Upper Offset For Smooth Shadow
	float density_smooth = get_base(vec4(world_pos, r_ori.w), vec4( vec3(0.0, 1.0, 0.0), render_smooth_shadow_offset), transform);
	density_smooth = exp( max(-density_smooth + render_smooth_shadow_bias, 0.0) * -render_smooth_shadow_amount * 0.001);
	// Cloud Density At Screen Space Offset (Used For Henyey Greenstein To Determine Density)
	float density_offset_sss = get_base(vec4(world_pos, r_ori.w), vec4(r_dir.xyz, 50.0), transform);
	density_offset_sss = mix(density_offset_sss, get_detail(vec4(world_pos, r_ori.w), vec4(r_dir.xyz, 50.0), vec4(transform.xyz, detail_scale) ), detail_amount );
	// Cloud Inner Density
	float inner_density = density;
	inner_density = min(inner_density, density_offset_sss);
	// Henhey Greenstein Function
	float hg_mask = 1.0 - exp( inner_density * render_hg_mask );
	float hg_luminance = henyey_greenstein(cos_theta, clamp(render_hg_base - hg_mask, -1.0, 1.0) ) * render_hg_amount;
	// Color Lighting
	vec3 hg_color = mix(vec3(hg_luminance), hg_luminance * sun_light_color, pow(cos_theta * 0.5 + 0.5, render_hg_color_power) * render_hg_color_saturation );
	
	// Sky Sample Ray
	// Maybe this can be optimized with less normalizations or less samples (but currently this gives best scattering quality)
	vec3 noise_vector_c = normalize(hash33(world_pos) - 0.5);
	vec3 noise_vector_1 = normalize(hash33(world_pos * 1.067) - 0.5);
	vec3 noise_vector_2 = cross(noise_vector_1, noise_vector_c);
	vec3 noise_vector_3 = cross(noise_vector_1, noise_vector_2);
	vec3 noise_vector_4 = normalize(hash33(world_pos * 0.971) - 0.5);
	vec3 noise_vector_5 = cross(noise_vector_4, noise_vector_c);
	vec3 noise_vector_6 = cross(noise_vector_4, noise_vector_5);
	
	noise_vector_1 *= render_normal_blur;
	noise_vector_2 *= render_normal_blur;
	noise_vector_3 *= render_normal_blur;
	noise_vector_4 *= render_normal_blur;
	noise_vector_5 *= render_normal_blur;
	noise_vector_6 *= render_normal_blur;
	
	vec3 sky_ray1 = normalize(normal + noise_vector_1);
	vec3 sky_ray2 = normalize(normal - noise_vector_1);
	vec3 sky_ray3 = normalize(normal + noise_vector_2);
	vec3 sky_ray4 = normalize(normal - noise_vector_2);
	vec3 sky_ray5 = normalize(normal + noise_vector_3);
	vec3 sky_ray6 = normalize(normal - noise_vector_3);
	vec3 sky_ray7 = normalize(normal + noise_vector_4);
	vec3 sky_ray8 = normalize(normal - noise_vector_4);
	vec3 sky_ray9 = normalize(normal + noise_vector_5);
	vec3 sky_ray10 = normalize(normal - noise_vector_5);
	vec3 sky_ray11 = normalize(normal + noise_vector_6);
	vec3 sky_ray12 = normalize(normal - noise_vector_6);
	
	vec3 sky_tex = texture(buffer_sky, dir_to_skybox_uv(sky_ray1) ).xyz;
	sky_tex += texture(buffer_sky, dir_to_skybox_uv(sky_ray2) ).xyz;
	sky_tex += texture(buffer_sky, dir_to_skybox_uv(sky_ray3) ).xyz;
	sky_tex += texture(buffer_sky, dir_to_skybox_uv(sky_ray4) ).xyz;
	sky_tex += texture(buffer_sky, dir_to_skybox_uv(sky_ray5) ).xyz;
	sky_tex += texture(buffer_sky, dir_to_skybox_uv(sky_ray6) ).xyz;
	sky_tex += texture(buffer_sky, dir_to_skybox_uv(sky_ray7) ).xyz;
	sky_tex += texture(buffer_sky, dir_to_skybox_uv(sky_ray8) ).xyz;
	sky_tex += texture(buffer_sky, dir_to_skybox_uv(sky_ray9) ).xyz;
	sky_tex += texture(buffer_sky, dir_to_skybox_uv(sky_ray10) ).xyz;
	sky_tex += texture(buffer_sky, dir_to_skybox_uv(sky_ray11) ).xyz;
	sky_tex += texture(buffer_sky, dir_to_skybox_uv(sky_ray12) ).xyz;
	
	sky_tex *= 0.08333333333333333333333333333; // 1.0 / 12.0 - 12 samples
	sky_tex = saturation(sky_tex, render_sky_color_saturation);
	
	// Calculate Back Distance of BBox For Light Ray Start Point
	float light_back_height = max( abs(world_pos.y - base_height - base_scale * 0.5) , 0.0);
	float light_dist_back = light_back_height / abs(sun_light_direction.y);
	// Light March Stop Condition
	float dist_light = 0.0;
	// Light Iterations Based On Distance
	int l_step_max = int(L_STEP_MIN + pow4(1.0 - dist_ori / L_STEP_MIN_DIST) * L_STEP_MAX);
	
	for(int l_step = 0; l_step < l_step_max; l_step++) {
		vec3 l_step_pos = world_pos + sun_light_direction * light_dist_back;
		vec3 l_step_noise = (hash33(l_step_pos) - 0.5) * render_direct_shadow_jitter;
		float l_dist = get_base(vec4(l_step_pos, r_ori.w), vec4(-sun_light_direction.xyz + l_step_noise, dist_light), transform);
		
		if(l_dist < detail_dist) {
			l_dist = mix(l_dist, get_detail(vec4(l_step_pos, r_ori.w), vec4(-sun_light_direction.xyz + l_step_noise, dist_light), transform), detail_amount );
			if(l_dist < 1.0) {
				break;
			}
		}
		
		dist_light += l_dist;
	}
	
	// Short Distance Shadow
	float short_shadow_mask = get_base(vec4(world_pos, r_ori.w), vec4(sun_light_direction, render_short_shadow_dist), transform);
	short_shadow_mask = mix(short_shadow_mask, get_detail(vec4(world_pos, r_ori.w), vec4(sun_light_direction, render_short_shadow_dist), vec4(transform.xyz, detail_scale) ), detail_amount );
	short_shadow_mask = exp( max(-short_shadow_mask, 0.0) * -render_short_shadow_amount);
	// Directional Shadow Mask Based On Distance To Raymarched Light Ray Hit
	float dir_shadow_mask = min( pow4( linearstepc(render_direct_shadow_ramp_dist, 0.0, light_dist_back - dist_light) ), short_shadow_mask);
	// Combined Color Output (Shadow as Mask)
	color_out = vec3( mix(sky_tex * ao * density_smooth, sky_tex + hg_color, dir_shadow_mask) );
}

void main() {
  float depth = length(u_camera - v_pos);
  // float fogFactor = clamp((depth - u_fog_distance.x) / (u_fog_distance.y - u_fog_distance.x), 0.0, 1.0);
  // if (fogFactor >= 1.0)
  //  discard;

  vec3 r_ori = u_camera;
  vec3 r_dir    = normalize(v_pos - u_camera);

  float r_start_height = max( abs(r_ori.y - base_height) - base_scale * 0.5 + R_DIST_START_OFFSET, 0.0);
	float r_dist_start = r_start_height / abs(r_dir.y);
	
	// Getting Cloud Values Via Raymarch Loop
	if (r_dist_start >= R_DIST_MAX)
    discard;

  // Cloud Transform + Wind (vec4 = X,Y,Z,Scale)
  vec4 transform = get_transform();
  
  // Buffer Vars (out, color_out)
  vec3 cloud_out; // vec3(ao, dist, alpha)
  raymarch_cloud(vec4(r_ori, u_time), vec4(r_dir, r_dist_start), transform, cloud_out );
  //out.z = step(hash13(r_dir * 1370.0), out.z);
  
  // Defer Lights To Get More Performance (its not physically correct but significiantly reduces alus)
  if (cloud_out.z <= 0.0)
    discard;
  
  vec3 color_out = cloud_out;
  lightmarch_cloud(vec4(r_ori, u_time), vec4(r_dir, r_dist_start), transform, color_out );
  
  fragColor = vec4(
    max(color_out, 0.0),
    cloud_out.z * pow3(linearstepc(R_DIST_MAX, 3000.0, cloud_out.y))
  );
  
  // vec3 depth_pos = r_ori + r_dir * clamp(out.y, -CAMERA_CLIP, CAMERA_CLIP);
  
  // vec4 sdf_ndc = PROJECTION_MATRIX * VIEW_MATRIX * vec4(depth_pos, 1.0);
  // DEPTH = sdf_ndc.z / sdf_ndc.w;
}