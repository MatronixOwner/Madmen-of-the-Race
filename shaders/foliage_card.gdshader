shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_disabled, diffuse_burley, specular_schlick_ggx;

// Листва на картах: альфа-скад, ветер, просвечивание на солнце.
// Такой подход используют в реальных играх: карта читается лучше
// геометрии и стоит 2 треугольника вместо сотен.

uniform sampler2D card_tex : source_color, filter_linear_mipmap, repeat_disable;
uniform float alpha_scissor : hint_range(0.05, 0.9) = 0.38;

uniform vec3 tint : source_color = vec3(1.55, 1.55, 1.45);
uniform float wind_strength : hint_range(0.0, 1.0) = 0.10;
uniform float wind_speed : hint_range(0.0, 5.0) = 1.1;
uniform float translucency : hint_range(0.0, 2.0) = 0.55;
uniform float ambient_boost : hint_range(0.0, 1.0) = 0.22;

// Затенение внутри кроны: снизу темнее, сверху светлее
uniform float depth_shading : hint_range(0.0, 1.0) = 0.22;

varying vec3 world_pos;
varying float height_local;
varying float phase;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	height_local = VERTEX.y;
	phase = INSTANCE_CUSTOM.x * 6.283;

	// Каждая карта качается по-своему
	float gust = sin(TIME * wind_speed * 0.4 + world_pos.x * 0.08 + world_pos.z * 0.06);
	gust = gust * 0.5 + 0.5;
	float w = sin(TIME * wind_speed + phase + world_pos.x * 0.25) * 0.6
		+ sin(TIME * wind_speed * 1.9 + phase * 1.7) * 0.25
		+ gust * 0.5;
	float amount = w * wind_strength;
	VERTEX.x += amount;
	VERTEX.z += amount * 0.6;
}

void fragment() {
	vec4 tex = texture(card_tex, UV);
	if (tex.a < alpha_scissor) {
		discard;
	}

	vec3 col = tex.rgb * tint * COLOR.rgb;

	// Затенение по глубине кроны: центр и низ темнее
	float shade = mix(1.0 - depth_shading, 1.0, clamp(height_local * 0.5 + 0.5, 0.0, 1.0));
	col *= shade;
	// Компенсация: без неё листва уходит в чёрный
	col *= 1.35;

	ALBEDO = col;
	// Небольшая подсветка, чтобы листва не проваливалась в тень
	EMISSION = col * ambient_boost;
	ROUGHNESS = 0.88;
	SPECULAR = 0.16;
	BACKLIGHT = col * translucency;
	SSS_STRENGTH = 0.15;
}
