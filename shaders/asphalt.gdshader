shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_disabled, diffuse_burley, specular_schlick_ggx;

// Асфальт: PBR-текстуры + мокрость + лужи.
// Минималистичный и предсказуемый: если текстуры не заданы,
// дорога всё равно рисуется серой, а не чёрной.

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D roughness_tex : filter_linear_mipmap, repeat_enable;

uniform float uv_scale = 0.35;
uniform float normal_strength : hint_range(0.0, 4.0) = 1.0;
uniform float base_brightness : hint_range(0.0, 3.0) = 0.55;
// Холодный оттенок отделяет асфальт от травы
uniform vec3 tint : source_color = vec3(0.92, 0.94, 1.0);

// 0 — сухо, 1 — ливень
uniform float wetness : hint_range(0.0, 1.0) = 0.0;
uniform float wet_darkening : hint_range(0.0, 1.0) = 0.55;
uniform float wet_roughness : hint_range(0.0, 1.0) = 0.18;

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 uv = world_pos.xz * uv_scale;

	vec3 albedo = texture(albedo_tex, uv).rgb;
	// Слегка разбавить второй частотой, чтобы не читался тайлинг
	vec3 albedo_far = texture(albedo_tex, world_pos.xz * uv_scale * 0.23 + vec2(0.37)).rgb;
	albedo = mix(albedo, albedo_far, 0.3) * base_brightness * tint;

	float rough = texture(roughness_tex, uv).r;
	vec3 n = texture(normal_tex, uv).rgb * 2.0 - 1.0;

	// Мокрость: темнее и глаже
	albedo = mix(albedo, albedo * (1.0 - wet_darkening), wetness);
	rough = mix(rough, wet_roughness, wetness);

	ALBEDO = albedo;
	ROUGHNESS = clamp(rough, 0.03, 1.0);
	METALLIC = 0.0;
	SPECULAR = mix(0.4, 0.7, wetness);
	// NORMAL_MAP в Godot 4 — vec3 в тангентном пространстве
	NORMAL_MAP = normalize(vec3(n.xy * normal_strength, n.z));
	NORMAL_MAP_DEPTH = 1.0;
}
