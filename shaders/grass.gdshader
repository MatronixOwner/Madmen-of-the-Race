shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_disabled, diffuse_burley, specular_schlick_ggx;

// Трава: альфа-скад по текстуре пучка, ветер по вершинам,
// просвечивание на солнце. Пучок — скрещённые квады.

uniform sampler2D blade_tex : source_color, filter_linear_mipmap, repeat_disable;

uniform float alpha_scissor : hint_range(0.0, 1.0) = 0.35;
uniform vec3 tint : source_color = vec3(1.35, 1.35, 1.25);

uniform float wind_strength : hint_range(0.0, 1.0) = 0.12;
uniform float wind_speed : hint_range(0.0, 6.0) = 1.4;
uniform float wind_gust : hint_range(0.0, 2.0) = 0.5;

uniform float translucency : hint_range(0.0, 2.0) = 0.6;
uniform float color_variation : hint_range(0.0, 1.0) = 0.25;

varying float tip_mask;
varying vec3 world_pos;
varying float random_phase;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	// 0 у корня, 1 у кончика (квад высотой 1)
	tip_mask = clamp(VERTEX.y, 0.0, 1.0);
	random_phase = INSTANCE_CUSTOM.x * 6.283;

	// Порывы ветра идут волной по местности
	float gust = sin(TIME * wind_speed * 0.3 + world_pos.x * 0.05 + world_pos.z * 0.04);
	gust = gust * 0.5 + 0.5;
	float wave = sin(TIME * wind_speed * 1.5 + random_phase + world_pos.x * 0.3);
	float wave2 = sin(TIME * wind_speed * 2.3 + random_phase * 1.6 + world_pos.z * 0.4);

	float bend = (wave * 0.55 + wave2 * 0.2 + gust * wind_gust) * wind_strength;
	// Гнётся только верхушка
	VERTEX.x += bend * tip_mask * tip_mask;
	VERTEX.z += bend * tip_mask * tip_mask * 0.55;
}

void fragment() {
	vec4 tex = texture(blade_tex, UV);
	// Альфа-скад, а не смешивание: без сортировки и артефактов
	if (tex.a < alpha_scissor) {
		discard;
	}

	vec3 col = tex.rgb * tint * COLOR.rgb;

	// Разная яркость пучков — поле не выглядит однородным
	float v = 0.88 + random_phase * 0.035;
	col *= v * (1.0 + color_variation * (tip_mask - 0.5) * 0.5);

	ALBEDO = col;
	ROUGHNESS = 0.85;
	SPECULAR = 0.15;
	// Просвечивание: трава светится на солнце насквозь
	BACKLIGHT = col * translucency;
	EMISSION = col * 0.10;
	SSS_STRENGTH = 0.2;
}
