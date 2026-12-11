shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_disabled, diffuse_burley, specular_schlick_ggx;

// Асфальт с мокростью, лужами и двухмасштабным рельефом.
// Мокрая поверхность темнее, глянцевее и даёт отражения неба.

uniform sampler2D albedo_tex : source_color, hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D roughness_tex : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform sampler2D puddle_noise : hint_default_white, filter_linear_mipmap, repeat_enable;

uniform float uv_scale : hint_range(0.01, 4.0) = 0.35;
uniform float detail_scale : hint_range(0.1, 20.0) = 3.7;

// 0 — сухо, 1 — ливень
uniform float wetness : hint_range(0.0, 1.0) = 0.0;
uniform float puddle_amount : hint_range(0.0, 1.0) = 0.55;
uniform float puddle_threshold : hint_range(0.0, 1.0) = 0.52;

uniform vec3 dry_tint : source_color = vec3(1.0, 1.0, 1.02);
uniform vec3 wet_tint : source_color = vec3(0.16, 0.17, 0.18);
uniform float normal_strength : hint_range(0.0, 3.0) = 1.0;
uniform float detail_fade_distance : hint_range(10.0, 400.0) = 90.0;

// Рябь от дождя
uniform float ripple_strength : hint_range(0.0, 1.0) = 0.0;
uniform float ripple_speed = 6.0;
uniform float ripple_scale = 22.0;

varying vec3 world_pos;
varying vec3 world_normal;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

// Простая функция шума для ряби
float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453123);
}

float ripple(vec2 uv, float t) {
	vec2 cell = floor(uv);
	vec2 f = fract(uv);
	float h = 0.0;
	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			vec2 offset = vec2(float(x), float(y));
			vec2 id = cell + offset;
			float rnd = hash(id);
			vec2 center = offset + vec2(rnd, fract(rnd * 17.3)) - f;
			float dist = length(center);
			float phase = fract(t * (0.6 + rnd) + rnd);
			float ring = sin((dist - phase * 1.4) * 28.0) * exp(-dist * 4.5);
			ring *= smoothstep(1.0, 0.0, phase);
			h += ring;
		}
	}
	return h;
}

void fragment() {
	vec2 uv = world_pos.xz * uv_scale;
	float dist = length(VERTEX);

	// Базовый цвет: два масштаба для устранения тайлинга
	vec3 base_a = texture(albedo_tex, uv).rgb;
	vec3 base_b = texture(albedo_tex, uv * 0.23 + vec2(0.37, 0.61)).rgb;
	vec3 base = mix(base_a, base_b, 0.35) * dry_tint;

	// Карта луж
	float noise = texture(puddle_noise, world_pos.xz * 0.021).r;
	float noise2 = texture(puddle_noise, world_pos.xz * 0.087).r;
	float puddle = smoothstep(puddle_threshold, puddle_threshold + 0.14, noise * 0.7 + noise2 * 0.3);
	puddle *= puddle_amount * wetness;

	// Мокрый асфальт темнее
	vec3 col = mix(base, wet_tint, wetness * 0.75);
	col = mix(col, wet_tint * 0.55, puddle);

	// Нормали: основной + детальный масштаб, затухающий по расстоянию
	vec3 n1 = texture(normal_tex, uv).rgb * 2.0 - 1.0;
	float detail_fade = 1.0 - smoothstep(detail_fade_distance * 0.35, detail_fade_distance, dist);
	vec3 n2 = texture(normal_tex, uv * detail_scale).rgb * 2.0 - 1.0;
	vec3 n = normalize(n1 * normal_strength + n2 * detail_fade * 0.55);

	// Рябь дождя сглаживает нормали в лужах
	if (ripple_strength > 0.0 && puddle > 0.01) {
		float r = ripple(world_pos.xz * ripple_scale, TIME * ripple_speed);
		n.xz += vec2(r) * ripple_strength * puddle * 0.35;
		n = normalize(n);
	}

	// Шероховатость: сухо — шершаво, мокро — гладко, лужа — зеркало
	float rough_map = texture(roughness_tex, uv).r;
	float rough = mix(rough_map * 0.85 + 0.15, 0.16, wetness);
	rough = mix(rough, 0.035, puddle);

	ALBEDO = col;
	ROUGHNESS = clamp(rough, 0.02, 1.0);
	METALLIC = mix(0.0, 0.06, wetness);
	SPECULAR = mix(0.35, 0.62, wetness);
	NORMAL_MAP = n * 0.5 + 0.5;
	NORMAL_MAP_DEPTH = 1.0;

	// Небольшая подсветка от луж для объёма
	AO = mix(1.0, 0.72, puddle);
	AO_LIGHT_AFFECT = 0.35;
}
