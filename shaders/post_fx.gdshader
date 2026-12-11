shader_type canvas_item;

// Пост-обработка: виньетка, хроматическая аберрация, зерно,
// лёгкий сдвиг цветов и радиальный блюр по краям. Всё настраивается.

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;

// Виньетка
uniform float vignette_strength : hint_range(0.0, 2.0) = 0.55;
uniform float vignette_softness : hint_range(0.05, 1.0) = 0.55;

// Хроматическая аберрация
uniform float aberration : hint_range(0.0, 0.05) = 0.0016;

// Зерно плёнки
uniform float grain_amount : hint_range(0.0, 0.3) = 0.028;
uniform float grain_speed = 12.0;

// Блюм по краям (имитация грязного объектива)
uniform float edge_blur : hint_range(0.0, 1.0) = 0.0;

// Цветокоррекция
uniform float saturation : hint_range(0.0, 2.0) = 1.08;
uniform float contrast : hint_range(0.5, 2.0) = 1.05;
uniform float lift : hint_range(0.0, 0.2) = 0.012;

// Скоростной эффект: увеличивается на высокой скорости
uniform float speed_blur : hint_range(0.0, 1.0) = 0.0;
uniform float speed_center_scale : hint_range(0.1, 2.0) = 0.75;

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

void fragment() {
	vec2 uv = SCREEN_UV;
	vec2 center = vec2(0.5);
	vec2 from_center = uv - center;
	float dist = length(from_center) * 1.414;

	// Хроматическая аберрация усиливается к краям
	float ab = aberration * dist * (1.0 + speed_blur * 2.0);
	vec3 col;
	col.r = texture(screen_tex, uv + from_center * ab).r;
	col.g = texture(screen_tex, uv).g;
	col.b = texture(screen_tex, uv - from_center * ab).b;

	// Радиальный блюр на скорости
	if (speed_blur > 0.001) {
		vec2 dir = from_center * speed_blur * 0.035;
		vec3 blurred = vec3(0.0);
		for (int i = 1; i <= 4; i++) {
			float k = float(i) / 4.0;
			vec2 sample_uv = uv - dir * k;
			blurred += texture(screen_tex, sample_uv).rgb;
		}
		blurred /= 4.0;
		float mask = smoothstep(speed_center_scale * 0.3, 1.0, dist);
		col = mix(col, blurred, mask * speed_blur);
	}

	// Круговой блюр по краям
	if (edge_blur > 0.001) {
		vec3 edge = vec3(0.0);
		float radius = 0.004 * edge_blur;
		for (int i = 0; i < 4; i++) {
			float a = float(i) * 1.5708;
			edge += texture(screen_tex, uv + vec2(cos(a), sin(a)) * radius).rgb;
		}
		edge *= 0.25;
		col = mix(col, edge, smoothstep(0.55, 1.0, dist) * edge_blur * 0.6);
	}

	// Виньетка
	float vig = smoothstep(1.0, 1.0 - vignette_softness, dist);
	vig = mix(1.0, vig, vignette_strength);
	col *= vig;

	// Цветокоррекция
	float luma = dot(col, vec3(0.299, 0.587, 0.114));
	col = mix(vec3(luma), col, saturation);
	col = (col - 0.5) * contrast + 0.5 + lift;
	col = max(col, vec3(0.0));

	// Зерно
	float grain = hash12(uv * vec2(1920.0, 1080.0) + fract(TIME * grain_speed) * 100.0) - 0.5;
	col += grain * grain_amount;

	COLOR = vec4(col, 1.0);
}
