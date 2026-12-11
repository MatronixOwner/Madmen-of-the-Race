extends Node
## Снимает набор скриншотов для проверки графики.
## Запуск: godot --path . res://tools/screenshot.tscn -- --shots=3 --out=/tmp/shots
##
## Работает и в CI (через xvfb с программным рендером), и локально.

var _out_dir: String = "user://shots"
var _shots: int = 3
var _frame_wait: int = 12
var _shot_index: int = 0
var _frame_counter: int = 0
var _car: Vehicle
var _main: Node3D


var _report: PackedStringArray = PackedStringArray()


func _log(line: String) -> void:
	_report.append(line)
	print("[diag] " + line)


func _ready() -> void:
	_parse_args()
	DirAccess.make_dir_recursive_absolute(_out_dir)
	print("[screenshot] каталог: ", ProjectSettings.globalize_path(_out_dir))

	_main = load("res://scenes/main.tscn").instantiate() as Node3D
	add_child(_main)

	_await_frame()


func _parse_args() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			_out_dir = arg.trim_prefix("--out=")
		elif arg.begins_with("--shots="):
			_shots = int(arg.trim_prefix("--shots="))


func _await_frame() -> void:
	for _i in 8:
		await get_tree().process_frame

	_car = _main.get_node_or_null("CarPlayer") as Vehicle
	# Отключаем игровую камеру, чтобы она не перехватывала вид.
	# Отключаем только логику слежения, саму камеру оставляем —
	# иначе вьюпорт останется без активной камеры.
	var rig := _main.get_node_or_null("CameraRig") as CameraRig
	if rig != null:
		rig.set_physics_process(false)
		rig.set_process(false)

	# Диагностика: что вообще построилось в мире.
	_report_scene()

	# Ставим машину на трассу и даём физике устояться.
	if _car != null and _main.get_node_or_null("Track") != null:
		var tr := _main.get_node_or_null("Track") as Track
		_log("spawn: pos=%s dist=%.2f" % [str(_car.global_position), tr.distance_to_centerline(_car.global_position)])
	await _settle()
	if _car != null and _main.get_node_or_null("Track") != null:
		var tr2 := _main.get_node_or_null("Track") as Track
		_log("after settle: pos=%s dist=%.2f vel=%s" % [
			str(_car.global_position), tr2.distance_to_centerline(_car.global_position),
			str(_car.linear_velocity)
		])
	await _capture_sequence()
	quit_now()


func _report_scene() -> void:
	var forest := _main.get_node_or_null("Track/Forest")
	if forest != null:
		for child in forest.get_children():
			if child is MultiMeshInstance3D:
				var mm: MultiMeshInstance3D = child as MultiMeshInstance3D
				var count: int = mm.multimesh.instance_count if mm.multimesh != null else -1
				_log("Forest/%s: instances=%d" % [child.name, count])
	else:
		_log("Forest NOT FOUND")

	var track := _main.get_node_or_null("Track") as Track
	if track != null and _car != null:
		var d: float = track.distance_to_centerline(_car.global_position)
		_log("car_to_centerline=%.2f m (полуширина дороги 6.0)" % d)

	var asphalt := _main.get_node_or_null("Track/Asphalt") as MeshInstance3D
	if asphalt != null and asphalt.mesh != null:
		_log("asphalt: surfaces=%d size=%s" % [
			asphalt.mesh.get_surface_count(), str(asphalt.mesh.get_aabb().size)
		])
		var body := _main.get_node_or_null("Track/AsphaltBody/Shape")
		_log("asphalt_collision=%s" % str(body != null))
	else:
		_log("asphalt NOT CREATED")


## Ждём, пока машина встанет на колёса.
func _settle() -> void:
	for _i in 90:
		await get_tree().physics_frame


func _capture_sequence() -> void:
	# Все ракурсы — статичные камеры в мировых координатах относительно машины.
	# Так снимок не зависит от инерции CameraRig.
	await _wait_frames(_frame_wait)
	await _static_shot("01_rear", Vector3(0, 1.9, 7.5), 1.0)
	await _static_shot("02_side", Vector3(7.0, 1.5, 0.5), 0.8)
	await _static_shot("03_front", Vector3(0.5, 1.6, -7.0), 0.8)
	await _static_shot("04_above", Vector3(9.0, 9.0, 9.0), 0.6)
	await _static_shot("05_driver_eye", Vector3(0, 1.35, 6.0), 0.7)


## Статичная камера: offset от машины, смотрит на цель на высоте look_height.
func _static_shot(name: String, offset: Vector3, look_height: float) -> void:
	var car_pos: Vector3 = _car.global_position if _car != null else Vector3.ZERO

	# Двигаем ту камеру, которая реально рендерит кадр: новый Camera3D
	# может не стать текущим в этом вьюпорте.
	var cam: Camera3D = get_viewport().get_camera_3d()
	if cam == null:
		_log("камеры нет, снимок " + name + " пропущен")
		return

	# Отвязываем от SpringArm3D, иначе родитель перезапишет трансформ.
	if cam.get_parent() != _main:
		cam.reparent(_main, false)
	cam.top_level = true
	cam.fov = 60.0
	cam.near = 0.05
	cam.far = 2000.0
	cam.global_position = car_pos + offset

	var target: Vector3 = car_pos + Vector3.UP * look_height
	if offset.y > 20.0:
		target = car_pos + Vector3(0, 0, -12)
	cam.look_at(target, Vector3.UP)

	await _wait_frames(_frame_wait)
	_save(name)


func _wait_frames(count: int) -> void:
	for _i in count:
		await get_tree().process_frame


func _save(name: String) -> void:
	await RenderingServer.frame_post_draw
	var img: Image = get_viewport().get_texture().get_image()
	if img == null:
		print("[screenshot] не удалось получить кадр для ", name)
		return
	var path: String = _out_dir.path_join("%s.png" % name)
	var err: int = img.save_png(path)
	var cam := get_viewport().get_camera_3d()
	var cam_pos: Vector3 = cam.global_position if cam != null else Vector3.ZERO
	var cam_fwd: Vector3 = -cam.global_transform.basis.z if cam != null else Vector3.ZERO
	var car_pos: Vector3 = _car.global_position if _car != null else Vector3.ZERO
	_log("shot %s cam=%s car=%s dist=%.1f err=%d" % [
		name, str(cam_pos), str(car_pos), cam_pos.distance_to(car_pos), err
	])


func quit_now() -> void:
	var report_path: String = _out_dir.path_join("report.txt")
	var f := FileAccess.open(report_path, FileAccess.WRITE)
	if f != null:
		f.store_string("\n".join(_report))
		f.close()
	get_tree().quit()
