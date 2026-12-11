shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// Автомобильная краска: металлик, лак (clearcoat), процедурные хлопья,
// Fresnel-подсветка кромок. Работает без текстур — только параметры.

uniform vec3 paint_color : source_color = vec3(0.55, 0.03, 0.05);
uniform vec3 flake_color : source_color = vec3(0.85, 0.85, 0.9);

uniform float metallic : hint_range(0.0, 1.0) = 0.72;
uniform float roughness : hint_range(0.0, 1.0) = 0.28;
uniform float clearcoat : hint_range(0.0, 1.0) = 1.0;
uniform float clearcoat_roughness : hint_range(0.0, 1.0) = 0.06;

// Металлические хлопья
uniform float flake_scale : hint_range(10.0, 3000.0) = 1400.0;
uniform float flake_strength : hint_range(0.0, 1.0) = 0.22;

// Грязь по низу кузова
uniform float dirt_amount : hint_range(0.0, 1.0) = 0.0;
uniform vec3 dirt_color : source_color = vec3(0.28, 0.24, 0.19);
uniform float dirt_height : hint_range(0.0, 2.0) = 0.55;

// Микроцарапины на лаке
uniform sampler2D scratch_tex : hint_default_white, filter_linear_mipmap;
uniform float scratch_strength : hint_range(0.0, 1.0) = 0.3;

varying vec3 world_pos;
varying vec3 world_normal;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

float hash13(vec3 p) {
	p = fract(p * 0.1031);
	p += dot(p, p.zyx + 31.32);
	return fract((p.x + p.y) * p.z);
}

void fragment() {
	// Трёхмерный шум хлопьев — не зависит от UV, работает на любой геометрии
	vec3 cell = floor(world_pos * flake_scale);
	float flake = hash13(cell);
	// Только часть хлопьев ярко вспыхивает
	flake = smoothstep(0.86, 1.0, flake);

	vec3 col = paint_color;
	col += flake_color * flake * flake_strength;

	// Микроцарапины
	vec3 scratch = texture(scratch_tex, world_pos.xz * 0.6).rgb;
	float scratch_mask = (scratch.r) * scratch_strength * 0.25;

	// Грязь у порогов: по мировой высоте относительно машины
	float dirt_fade = 1.0 - smoothstep(0.0, dirt_height, world_pos.y - NODE_POSITION_WORLD.y);
	float dirt = dirt_fade * dirt_amount;
	col = mix(col, dirt_color, dirt * 0.8);

	ALBEDO = col;
	METALLIC = mix(metallic, 0.0, dirt);
	ROUGHNESS = clamp(roughness + dirt * 0.55 + scratch_mask, 0.02, 1.0);

	// Лак: слой лака поверх краски (Godot 4 clearcoat)
	CLEARCOAT = clearcoat * (1.0 - dirt);
	CLEARCOAT_ROUGHNESS = clamp(clearcoat_roughness + dirt * 0.4, 0.0, 1.0);

	// Кромочная подсветка (эффект "мокрой" краски на изгибах)
	float fresnel = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 4.0);
	EMISSION = flake_color * fresnel * 0.035;
}
