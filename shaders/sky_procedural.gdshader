shader_type sky;

// Процедурное небо: градиент, солнце с ореолом, облака с параллаксом.
// Не требует HDRI — работает на любой машине, заменяется на HDRI одной строкой.

uniform vec3 zenith_color : source_color = vec3(0.09, 0.24, 0.52);
uniform vec3 horizon_color : source_color = vec3(0.68, 0.78, 0.88);
uniform vec3 ground_color : source_color = vec3(0.22, 0.21, 0.19);
uniform vec3 sun_color : source_color = vec3(1.0, 0.92, 0.78);

uniform float sun_disk_size : hint_range(0.999, 0.9999) = 0.9994;
uniform float sun_glow : hint_range(0.0, 3.0) = 1.0;
uniform float horizon_sharpness : hint_range(0.5, 8.0) = 2.6;

uniform float cloud_coverage : hint_range(0.0, 1.0) = 0.45;
uniform float cloud_scale : hint_range(0.5, 20.0) = 3.2;
uniform float cloud_speed = 0.006;
uniform float cloud_brightness : hint_range(0.0, 2.0) = 1.0;
uniform vec3 cloud_color : source_color = vec3(0.92, 0.94, 0.98);

uniform float stars : hint_range(0.0, 1.0) = 0.0;

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453123);
}

float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(
		mix(hash(i), hash(i + vec2(1.0, 0.0)), u.x),
		mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), u.x),
		u.y
	);
}

float fbm(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 5; i++) {
		v += a * noise(p);
		p *= 2.03;
		a *= 0.5;
	}
	return v;
}

void sky() {
	vec3 dir = normalize(EYEDIR);
	float h = dir.y;

	// Основной градиент неба
	float t = pow(clamp(h, 0.0, 1.0), 1.0 / horizon_sharpness);
	vec3 col = mix(horizon_color, zenith_color, t);

	// Земля под горизонтом
	if (h < 0.0) {
		col = mix(horizon_color, ground_color, clamp(-h * 3.0, 0.0, 1.0));
	}

	// Солнце
	if (LIGHT0_ENABLED) {
		float sun_dot = dot(dir, LIGHT0_DIRECTION);
		// Диск
		float disk = smoothstep(sun_disk_size, sun_disk_size + 0.0002, sun_dot);
		// Ореол
		float glow = pow(max(sun_dot, 0.0), 64.0) * 0.6 + pow(max(sun_dot, 0.0), 8.0) * 0.18;
		col += sun_color * (disk * 2.5 + glow * sun_glow * 0.5) * LIGHT0_ENERGY;

		// Облака подсвечиваются со стороны солнца
		col += cloud_color * pow(max(sun_dot, 0.0), 24.0) * 0.08;
	}

	// Облака
	if (h > -0.05 && cloud_coverage > 0.01) {
		vec2 cloud_uv = dir.xz / max(dir.y + 0.18, 0.05) * cloud_scale;
		cloud_uv += TIME * cloud_speed * vec2(1.0, 0.35);
		float c = fbm(cloud_uv);
		c = smoothstep(1.0 - cloud_coverage, 1.0, c * 1.15);
		// Затухание к горизонту
		c *= smoothstep(-0.02, 0.25, h);
		col = mix(col, cloud_color * cloud_brightness, c * 0.85);
	}

	// Звёзды
	if (stars > 0.0 && h > 0.0) {
		vec2 star_uv = dir.xz / max(abs(dir.y), 0.08) * 80.0;
		float s = hash(floor(star_uv));
		col += vec3(step(0.997, s) * stars * smoothstep(0.0, 0.4, h));
	}

	COLOR = col;
}
