shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, unshaded, shadows_disabled;

// Дождь: полосы, летящие вниз, с наклоном по скорости ветра.
// Рисуется на плоскости вокруг камеры, не требует частиц.

uniform float speed : hint_range(1.0, 40.0) = 18.0;
uniform float density : hint_range(10.0, 400.0) = 160.0;
uniform float streak_length : hint_range(0.5, 8.0) = 3.2;
uniform float opacity : hint_range(0.0, 1.0) = 0.28;
uniform vec3 rain_color : source_color = vec3(0.75, 0.82, 0.9);
uniform vec2 wind : hint_range(-1.0, 1.0) = vec2(0.25, 0.1);

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453123);
}

void fragment() {
	// Двигаем координаты вниз по времени, с учётом ветра
	vec2 uv = world_pos.xz * (density * 0.01);
	float fall = TIME * speed;
	uv.y += fall * 0.5;
	uv.x += wind.x * fall * 0.2;

	vec2 cell = floor(uv);
	vec2 f = fract(uv);
	float rnd = hash(cell);

	// Только часть ячеек содержит капли
	if (rnd > 0.25) {
		discard;
	}

	// Вытянутая вниз полоса внутри ячейки
	float x = abs(f.x - 0.5);
	float streak = smoothstep(0.42, 0.5, 1.0 - x);
	float length_mask = smoothstep(0.0, streak_length * 0.1, f.y) * smoothstep(1.0, 0.4, f.y);
	float alpha = streak * length_mask * opacity * (0.5 + rnd);

	// Затухание вдалеке, чтобы не было плотной стены
	float dist = length(world_pos - CAMERA_POSITION_WORLD);
	alpha *= smoothstep(45.0, 4.0, dist) * smoothstep(0.5, 3.0, dist);

	ALBEDO = rain_color;
	ALPHA = alpha;
}
