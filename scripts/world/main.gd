extends Node3D
## Связывает мир, машину, камеру, погоду и HUD.
## Здесь же — логика круга и респауна.

@export var car_scene_path: String = "res://scenes/car_player.tscn"

var _track: Track
var _car: Vehicle
var _camera_rig: CameraRig
var _weather: Weather
var _hud: CanvasLayer
var _env: Node3D
var _lap_start_time: float = 0.0


func _ready() -> void:
	_track = get_node_or_null("Track") as Track
	_car = get_node_or_null("CarPlayer") as Vehicle
	_camera_rig = get_node_or_null("CameraRig") as CameraRig
	_weather = get_node_or_null("Weather") as Weather
	_hud = get_node_or_null("HUD") as CanvasLayer
	_env = get_node_or_null("Environment") as Node3D
	_connect_scene()
	_place_car_at_spawn()


func _connect_scene() -> void:
	if _car != null and _camera_rig != null:
		_camera_rig.target = _car

	if _hud != null and _car != null:
		_hud.set("vehicle", _car)

	if _weather != null:
		var asphalt: MeshInstance3D = null
		if _track != null:
			asphalt = _track.get_node_or_null("Asphalt") as MeshInstance3D
		if asphalt != null:
			_weather.asphalt_material = asphalt.material_override as ShaderMaterial
		if _env != null:
			_weather.sun = _env.get_node_or_null("Sun") as DirectionalLight3D
			_weather.world_environment = _env.get_node_or_null("WorldEnvironment") as WorldEnvironment
		if _camera_rig != null:
			var cam: Camera3D = _camera_rig.get_node_or_null("SpringArm3D/Camera3D") as Camera3D
			_weather.camera = cam

	_lap_start_time = Time.get_ticks_msec() / 1000.0


func _place_car_at_spawn() -> void:
	if _car == null or _track == null:
		return
	var spawn: Transform3D = _track.spawn_transform()
	_car.global_transform = Transform3D(spawn.basis, spawn.origin + Vector3.UP * 1.2)
	_car.linear_velocity = Vector3.ZERO
	_car.angular_velocity = Vector3.ZERO


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("reset_car"):
		_reset_car()
	elif event.is_action_pressed("toggle_camera") and _camera_rig != null:
		_camera_rig.cycle_mode()


func _reset_car() -> void:
	if _car == null or _track == null:
		return
	# Ставим машину на трассу в ближайшей точке перед ней.
	var best_t: float = 0.0
	var best_dist: float = INF
	for i in 24:
		var t: float = float(i) / 24.0
		var xform: Transform3D = _track.sample_at(t)
		var d: float = xform.origin.distance_to(_car.global_position)
		if d < best_dist:
			best_dist = d
			best_t = t
	var xform: Transform3D = _track.sample_at(best_t)
	_car.global_transform = Transform3D(xform.basis, xform.origin + Vector3.UP * 1.4)
	_car.linear_velocity = Vector3.ZERO
	_car.angular_velocity = Vector3.ZERO
	_car.reset_physics_interpolation()
