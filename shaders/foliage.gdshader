shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, unshaded, shadows_disabled;

// Природная листва: ветер, двусторонний рендер, альфа-скад,
// просвечивание листьев на солнце (subsurface-подобный эффект).

uniform vec3 base_color : source_color = vec3(0.16, 0.28, 0.11);
uniform vec3 tip_color : source_color = vec3(0.32, 0.48, 0.17);
uniform float wind_strength : hint_range(0.0, 2.0) = 0.35;
uniform float wind_speed : hint_range(0.0, 5.0) = 1.1;
uniform float wind_frequency : hint_range(0.1, 10.0) = 2.4;
uniform float translucency : hint_range(0.0, 1.0) = 0.45;
uniform float color_variation : hint_range(0.0, 1.0) = 0.35;
uniform sampler2D leaf_tex : source_color, hint_default_white, filter_linear_mipmap;
uniform bool use_texture = false;
uniform float alpha_scissor : hint_range(0.0, 1.0) = 0.35;

varying vec3 world_pos;
varying float height_norm;
varying vec3 instance_offset;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	// Высота вершины в локальных координатах — для раскачки кроны.
	height_norm = clamp(VERTEX.y * 0.35 + 0.4, 0.0, 1.0);

	// Псевдослучайный сдвиг фазы на инстанс, чтобы деревья качались не синхронно.
	instance_offset = vec3(
		sin(INSTANCE_CUSTOM.x * 12.9),
		cos(INSTANCE_CUSTOM.y * 7.3),
		sin(INSTANCE_CUSTOM.z * 3.7)
	);

	float t = TIME * wind_speed + instance_offset.x;
	float sway = sin(t * wind_frequency + world_pos.x * 0.35) * 0.5;
	sway += sin(t * wind_frequency * 1.7 + world_pos.z * 0.5) * 0.25;
	sway += sin(t * wind_frequency * 0.31) * 0.25;

	vec3 offset = vec3(sway, 0.0, sway * 0.6) * wind_strength * height_norm * height_norm;
	VERTEX += offset;
}

void fragment() {
	vec4 tex = vec4(1.0);
	if (use_texture) {
		tex = texture(leaf_tex, UV);
		if (tex.a < alpha_scissor) {
			discard;
		}
	}

	// Вариация цвета по высоте и шуму — крона не плоская
	float variation = sin(world_pos.x * 1.7 + world_pos.z * 2.3) * 0.5 + 0.5;
	vec3 col = mix(base_color, tip_color, clamp(height_norm + variation * color_variation * 0.4, 0.0, 1.0));
	col *= 0.85 + variation * color_variation * 0.3;
	col *= tex.rgb;

	ALBEDO = col;
	ROUGHNESS = 0.82;
	SPECULAR = 0.22;
	BACKLIGHT = tip_color * translucency * 1.4;
	SSS_STRENGTH = 0.25;
	SSS_TRANSMITTANCE_COLOR = vec4(tip_color * 1.6, 0.6);
}
