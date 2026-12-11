class_name Weather
extends Node3D
## Погода: плавный переход между сухо/дождь, мокрый асфальт,
## GPU-дождь вокруг камеры, изменение неба и тумана.
##
## Переключение по клавише F, значение можно задать из кода.

signal weather_changed(wetness: float)

@export_group("Дождь")
## Включить дождь.
@export var raining: bool = false
## Скорость перехода между состояниями.
@export var transition_speed: float = 0.55
## Плотность капель при полном дожде.
@export var rain_amount: int = 9000

@export_group("Ссылки")
## Материал асфальта, которому передаётся мокрость.
@export var asphalt_material: Material
## Источник света — солнце, его яркость падает в дождь.
@export var sun: DirectionalLight3D
## Окружение — туман и небо меняются.
@export var world_environment: WorldEnvironment
## Камера, вокруг которой идёт дождь.
@export var camera: Camera3D

var wetness: float = 0.0
var _target_wetness: float = 0.0
var _rain_particles: GPUParticles3D
var _rain_material: ShaderMaterial


func _ready() -> void:
	_build_rain()
	_apply(0.0)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("toggle_rain"):
		toggle_weather()


## Включить/выключить дождь.
func toggle_weather() -> void:
	raining = not raining
	set_weather(raining)


## Задать погоду напрямую (true — дождь).
func set_weather(is_raining: bool) -> void:
	raining = is_raining
	_target_wetness = 1.0 if is_raining else 0.0
	if _rain_particles != null:
		_rain_particles.emitting = is_raining


func _process(delta: float) -> void:
	if absf(wetness - _target_wetness) > 0.001:
		wetness = move_toward(wetness, _target_wetness, transition_speed * delta)
		_apply(wetness)
		weather_changed.emit(wetness)

	_follow_camera()
	_scroll_rain(delta)


func _apply(w: float) -> void:
	_apply_wetness_to_road(w)

	if sun != null:
		sun.light_energy = lerpf(1.45, 0.42, w)
		sun.light_color = Color(1.0, 0.94, 0.85).lerp(Color(0.72, 0.78, 0.92), w)

	var env: Environment = null
	if world_environment != null:
		env = world_environment.environment
	if env != null:
		env.fog_density = lerpf(0.0055, 0.022, w)
		env.fog_light_color = Color(0.62, 0.7, 0.82).lerp(Color(0.46, 0.51, 0.6), w)
		env.volumetric_fog_density = lerpf(0.012, 0.035, w)
		env.ambient_light_energy = lerpf(0.9, 0.55, w)
		env.tonemap_exposure = lerpf(1.05, 0.92, w)
		env.adjustment_saturation = lerpf(1.08, 0.86, w)
		# Небо темнеет и уходит в серость
		var sky: Sky = env.sky
		if sky != null and sky.sky_material is ShaderMaterial:
			var mat: ShaderMaterial = sky.sky_material as ShaderMaterial
			mat.set_shader_parameter("cloud_coverage", lerpf(0.45, 0.92, w))
			var zenith := Color(0.09, 0.24, 0.52).lerp(Color(0.24, 0.27, 0.32), w)
			var horizon := Color(0.68, 0.78, 0.88).lerp(Color(0.42, 0.45, 0.5), w)
			mat.set_shader_parameter("zenith_color", zenith)
			mat.set_shader_parameter("horizon_color", horizon)
			mat.set_shader_parameter("cloud_brightness", lerpf(1.0, 0.62, w))
			mat.set_shader_parameter("sun_glow", lerpf(1.0, 0.15, w))

	if _rain_material != null:
		_rain_material.set_shader_parameter("opacity", w * 0.32)


## Мокрый асфальт: темнее, глаже, с отражениями.
func _apply_wetness_to_road(w: float) -> void:
	if asphalt_material is StandardMaterial3D:
		var mat: StandardMaterial3D = asphalt_material as StandardMaterial3D
		mat.albedo_color = Color(1, 1, 1).lerp(Color(0.42, 0.44, 0.48), w)
		mat.roughness = lerpf(1.0, 0.28, w)
		mat.metallic_specular = lerpf(0.45, 0.85, w)
	elif asphalt_material is ShaderMaterial:
		var shader_mat: ShaderMaterial = asphalt_material as ShaderMaterial
		shader_mat.set_shader_parameter("wetness", w)
		shader_mat.set_shader_parameter("ripple_strength", w * 0.55)


func _build_rain() -> void:
	_rain_particles = GPUParticles3D.new()
	_rain_particles.name = "RainParticles"
	_rain_particles.amount = rain_amount
	_rain_particles.lifetime = 1.6
	_rain_particles.preprocess = 1.0
	_rain_particles.emitting = raining
	_rain_particles.visibility_aabb = AABB(Vector3(-60, -20, -60), Vector3(120, 60, 120))
	_rain_particles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_rain_particles)

	var process := ParticleProcessMaterial.new()
	process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	process.emission_box_extents = Vector3(32, 18, 32)
	process.direction = Vector3(0.22, -1.0, 0.1)
	process.spread = 3.0
	process.initial_velocity_min = 22.0
	process.initial_velocity_max = 30.0
	process.gravity = Vector3(0, -9.8, 0)
	process.scale_min = 0.4
	process.scale_max = 1.4
	_rain_particles.process_material = process

	# Квад, вытянутый в полосу
	var quad := QuadMesh.new()
	quad.size = Vector2(0.02, 0.45)
	_rain_material = ShaderMaterial.new()
	_rain_material.shader = load("res://shaders/rain.gdshader")
	quad.material = _rain_material
	_rain_particles.draw_pass_1 = quad


func _follow_camera() -> void:
	if camera == null or _rain_particles == null:
		return
	_rain_particles.global_position = camera.global_position + Vector3.UP * 14.0


func _scroll_rain(_delta: float) -> void:
	pass
