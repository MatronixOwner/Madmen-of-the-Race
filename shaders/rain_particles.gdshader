shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, unshaded, shadows_disabled;

// Дождь на GPU-частицах: каждая частица — вытянутая полоса,
// летящая вниз вдоль своей скорости. Не требует CPU-обновлений.

uniform vec3 rain_color : source_color = vec3(0.72, 0.80, 0.92);
uniform float opacity : hint_range(0.0, 1.0) = 0.30;
uniform float streak : hint_range(0.0, 4.0) = 2.2;

void vertex() {
	// Растягиваем частицу вдоль направления движения
	vec3 vel = INSTANCE_CUSTOM.xyz;
	float speed = length(vel);
	if (speed > 0.01) {
		vec3 dir = vel / speed;
		// Растянуть квад вдоль направления полёта
		vec3 tangent = normalize(cross(dir, vec3(0.0, 1.0, 0.0) + vec3(0.001)));
		vec3 bitangent = cross(dir, tangent);
		VERTEX = tangent * VERTEX.x + bitangent * VERTEX.z + dir * VERTEX.y * streak;
	}
}

void fragment() {
	ALBEDO = rain_color;
	ALPHA = opacity;
}
