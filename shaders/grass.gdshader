shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_disabled, diffuse_burley, specular_schlick_ggx;

// Трава: ветер по вершинам, просвечивание на солнце, градиент от корня
// к кончику. Работает на пучках-квадах без текстур.

uniform vec3 root_color : source_color = vec3(0.035, 0.075, 0.020);
uniform vec3 tip_color : source_color = vec3(0.16, 0.26, 0.075);
uniform vec3 dry_color : source_color = vec3(0.30, 0.26, 0.11);

uniform float wind_strength : hint_range(0.0, 1.0) = 0.18;
uniform float wind_speed : hint_range(0.0, 6.0) = 1.5;
uniform float wind_gust : hint_range(0.0, 2.0) = 0.55;
uniform float dry_amount : hint_range(0.0, 1.0) = 0.25;
uniform float translucency : hint_range(0.0, 2.0) = 0.85;
uniform float variation : hint_range(0.0, 1.0) = 0.35;

varying float tip_mask;
varying vec3 world_pos;
varying float random_phase;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	// Высота вершины в пределах пучка (0 у корня, 1 у кончика).
	tip_mask = clamp(VERTEX.y * 2.2, 0.0, 1.0);
	// Фаза на инстанс — пучки качаются не в такт.
	random_phase = INSTANCE_CUSTOM.x * 6.283;

	// Порывы ветра: крупная волна по местности + мелкая рябь
	float gust = sin(TIME * wind_speed * 0.35 + world_pos.x * 0.06 + world_pos.z * 0.05);
	gust = gust * 0.5 + 0.5;
	float wave = sin(TIME * wind_speed * 1.6 + random_phase + world_pos.x * 0.35);
	float wave2 = sin(TIME * wind_speed * 2.7 + random_phase * 1.7 + world_pos.z * 0.5);

	float bend = (wave * 0.6 + wave2 * 0.25 + gust * wind_gust) * wind_strength;
	// Гнётся только верхушка, корень стоит на месте.
	VERTEX.x += bend * tip_mask * tip_mask * 0.55;
	VERTEX.z += bend * tip_mask * tip_mask * 0.30;
	VERTEX.y -= abs(bend) * tip_mask * tip_mask * 0.12;
}

void fragment() {
	// Градиент по высоте + сухие пятна
	vec3 col = mix(root_color, tip_color, tip_mask);
	float patch = sin(world_pos.x * 0.21) * cos(world_pos.z * 0.17);
	patch = clamp(patch * 0.5 + 0.5 + (random_phase - 3.14) * 0.06, 0.0, 1.0);
	col = mix(col, dry_color, patch * dry_amount);

	// Разная яркость пучков
	float tint = 0.85 + random_phase * 0.05;
	col *= tint;

	ALBEDO = col;
	ROUGHNESS = 0.88;
	SPECULAR = 0.18;
	// Просвечивание: трава светится на солнце насквозь
	BACKLIGHT = tip_color * translucency;
	SSS_STRENGTH = 0.15;
	SSS_TRANSMITTANCE_COLOR = vec4(tip_color * 2.2, 0.8);

	// Отсекаем невидимые края квадов, чтобы не было резких прямоугольников
	if (tip_mask < 0.02) {
		ALBEDO *= 0.6;
	}
}
