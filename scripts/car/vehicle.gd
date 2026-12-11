@tool
class_name Vehicle
extends RigidBody3D
## Машина игрока: подвеска, двигатель, коробка, сцепление шин.
##
## Физика считается вручную (не VehicleBody3D), чтобы получить
## предсказуемое поведение и аркадный/симуляторный баланс в одном классе.

signal gear_changed(gear: int)
signal engine_stalled

@export_group("Масса и кузов")
## Полная масса машины, кг.
@export var vehicle_mass: float = 1380.0
## Центр масс ниже геометрического центра (стабильность), м.
@export var center_of_mass_offset: Vector3 = Vector3(0, -0.28, 0)
## Аэродинамическое сопротивление.
@export var drag_coefficient: float = 0.38
## Прижимная сила на скорости.
@export var downforce: float = 4.2

@export_group("Двигатель")
## Максимальный крутящий момент, Н·м.
@export var max_torque: float = 420.0
## Максимальные обороты.
@export var max_rpm: float = 7600.0
## Обороты холостого хода.
@export var idle_rpm: float = 850.0
## Кривая крутящего момента от оборотов (0..1 по X = idle..max_rpm).
@export var torque_curve: Curve
## Передаточные числа (1-я ... последняя).
@export var gear_ratios: PackedFloat32Array = PackedFloat32Array(
	[3.42, 2.15, 1.52, 1.18, 0.96, 0.81]
)
## Главная пара.
@export var final_drive: float = 3.46

@export_group("Тормоза и руль")
## Максимальное тормозное усилие, Н.
@export var brake_force: float = 15000.0
## Тормоз ручника.
@export var handbrake_force: float = 9000.0
## Скорость поворота руля, рад/с.
@export var steer_speed: float = 3.4

@export_group("Колёса")
## Опорные точки колёс в локальных координатах.
@export var wheel_mounts: Array[Vector3] = [
	Vector3(-0.795, 0.05, -1.40),
	Vector3(0.795, 0.05, -1.40),
	Vector3(-0.795, 0.05, 1.40),
	Vector3(0.795, 0.05, 1.40),
]
@export var wheel_radius: float = 0.384
@export var suspension_rest: float = 0.28
@export var suspension_stiffness: float = 44000.0
@export var suspension_damping: float = 3600.0
@export var anti_roll_stiffness: float = 11000.0
@export var tyre_grip: float = 1.55

@export_group("Управление")
## Включить управление с клавиатуры.
@export var player_controlled: bool = true

# --- состояние ---
var throttle: float = 0.0
var brake_input: float = 0.0
var steer_input: float = 0.0
var handbrake: bool = false
var gear: int = 1
var rpm: float = 850.0
var speed_kmh: float = 0.0

var wheels: Array[WheelData] = []
var _steer: float = 0.0
var _shift_cooldown: float = 0.0
var _wheel_nodes: Array[Node3D] = []
var _wheel_base: Array[Vector3] = []
var _wheel_rest_y: Array[float] = []

@onready var _model: Node3D = get_node_or_null("Model")


func _ready() -> void:
	mass = vehicle_mass
	center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	center_of_mass = center_of_mass_offset
	if physics_material_override == null:
		physics_material_override = PhysicsMaterial.new()
	physics_material_override.friction = 0.9
	physics_material_override.bounce = 0.02
	can_sleep = false
	_build_wheels()
	if Engine.is_editor_hint():
		return
	_find_wheel_nodes()
	_apply_clean_paint()


func _build_wheels() -> void:
	wheels.clear()
	for i in wheel_mounts.size():
		var w := WheelData.new()
		w.mount = wheel_mounts[i]
		w.radius = wheel_radius
		w.rest_length = suspension_rest
		w.stiffness = suspension_stiffness
		w.damping = suspension_damping
		w.anti_roll = anti_roll_stiffness
		w.grip = tyre_grip
		# Передние колёса поворачиваются, задние — ведущие.
		w.steerable = i < 2
		w.drive_factor = 0.0 if i < 2 else 0.5
		w.brake_factor = 0.32 if i < 2 else 0.18
		wheels.append(w)


## Чистая автомобильная краска: заменяет материалы кузова модели.
## У исходной модели несколько пересекающихся слоёв краски — они дают
## пятна в рендере.
func _apply_clean_paint() -> void:
	if _model == null:
		return
	var paint := StandardMaterial3D.new()
	paint.albedo_color = Color(0.42, 0.015, 0.02)
	paint.metallic = 0.65
	paint.roughness = 0.24
	paint.metallic_specular = 0.6
	paint.clearcoat_enabled = true
	paint.clearcoat = 1.0
	paint.clearcoat_roughness = 0.08

	var glass := StandardMaterial3D.new()
	glass.albedo_color = Color(0.06, 0.08, 0.10, 0.55)
	glass.metallic = 0.4
	glass.roughness = 0.06
	glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	glass.cull_mode = BaseMaterial3D.CULL_DISABLED

	for mi in _model.find_children("*", "MeshInstance3D", true, false):
		var node: MeshInstance3D = mi as MeshInstance3D
		if node.mesh == null:
			continue
		for i in node.mesh.get_surface_count():
			var mat: Material = node.mesh.surface_get_material(i)
			if mat == null:
				continue
			var mat_name: String = mat.resource_name.to_lower()
			if mat_name.contains("paint"):
				node.set_surface_override_material(i, paint)
			elif mat_name.contains("glass") or mat_name.contains("window"):
				node.set_surface_override_material(i, glass)


func _find_wheel_nodes() -> void:
	_wheel_nodes.clear()
	_wheel_base.clear()
	if _model == null:
		return
	var names: Array[String] = ["WheelFrontL", "WheelFrontR", "WheelRearL", "WheelRearR"]
	for n in names:
		var node: Node3D = _model.find_child(n, true, false) as Node3D
		_wheel_nodes.append(node)
		# Запоминаем исходную позицию колеса: у модели это уже центр колеса,
		# а не origin всей машины, поэтому крутить нужно вокруг него.
		_wheel_base.append(node.position if node != null else Vector3.ZERO)


func _physics_process(delta: float) -> void:
	if Engine.is_editor_hint():
		return

	if player_controlled:
		_read_input()

	var t: Transform3D = global_transform
	var forward: Vector3 = -t.basis.z
	var right: Vector3 = t.basis.x
	var up: Vector3 = t.basis.y
	var velocity: Vector3 = linear_velocity

	_update_gearbox(delta, forward, velocity)
	var engine_torque: float = _engine_torque() * throttle
	engine_torque *= _gear_ratio()

	var space: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state

	for w in wheels:
		w.update_suspension(space, t, up, delta)

	_apply_anti_roll()
	_apply_tyre_forces(velocity, forward, right, engine_torque, delta)
	_apply_aero(velocity, up)
	_update_visuals()
	speed_kmh = velocity.length() * 3.6


func _apply_tyre_forces(
	velocity: Vector3,
	forward: Vector3,
	right: Vector3,
	engine_torque: float,
	delta: float
) -> void:
	var brake_total: float = brake_input * brake_force
	if handbrake:
		brake_total += handbrake_force

	for w in wheels:
		if w.steerable:
			w.steer_angle = _steer
		var car_forward: Vector3 = forward.rotated(Vector3.UP, w.steer_angle)
		var car_right: Vector3 = right.rotated(Vector3.UP, w.steer_angle)
		var wheel_brake: float = brake_total * w.brake_factor
		var force: Vector3 = w.tyre_force(
			velocity, car_forward, car_right, engine_torque, wheel_brake, delta
		)
		if w.contact:
			apply_force(w.suspension_force * Vector3.UP, w.contact_point - global_position)
			apply_force(force, w.contact_point - global_position)


func _apply_anti_roll() -> void:
	# Сравниваем сжатие левого и правого колеса одной оси.
	for axis in 2:
		var left: WheelData = wheels[axis * 2]
		var right_w: WheelData = wheels[axis * 2 + 1]
		if left.contact and right_w.contact:
			var diff: float = (left.compression - right_w.compression)
			var force: float = diff * left.anti_roll
			apply_force(-Vector3.UP * force, left.mount)
			apply_force(Vector3.UP * force, right_w.mount)


func _apply_aero(velocity: Vector3, up: Vector3) -> void:
	var v: float = velocity.length()
	if v < 0.5:
		return
	var drag: Vector3 = -velocity.normalized() * drag_coefficient * v * v * 1.6
	apply_central_force(drag)
	# Прижимная сила растёт с квадратом скорости.
	var df: float = downforce * v * v * 0.01
	apply_central_force(-up * df)


func _update_gearbox(delta: float, forward: Vector3, velocity: Vector3) -> void:
	var v_long: float = velocity.dot(forward)
	var wheel_rpm: float = absf(wheels[2].angular_speed) * 60.0 / TAU
	var target_rpm: float = wheel_rpm * _gear_ratio() * final_drive
	rpm = lerpf(rpm, clampf(target_rpm, idle_rpm, max_rpm), 1.0 - exp(-8.0 * delta))

	_shift_cooldown = maxf(_shift_cooldown - delta, 0.0)
	if _shift_cooldown > 0.0 or not player_controlled:
		return
	if rpm > max_rpm * 0.94 and gear < gear_ratios.size():
		gear += 1
		_shift_cooldown = 0.25
		gear_changed.emit(gear)
	elif rpm < max_rpm * 0.55 and gear > 1 and v_long < 3.0:
		gear -= 1
		_shift_cooldown = 0.25
		gear_changed.emit(gear)


func _engine_torque() -> float:
	if torque_curve == null:
		return max_torque * clampf(1.0 - pow(rpm / max_rpm, 2.0) * 0.55, 0.25, 1.0)
	var norm: float = clampf((rpm - idle_rpm) / (max_rpm - idle_rpm), 0.0, 1.0)
	return max_torque * torque_curve.sample(norm)


func _gear_ratio() -> float:
	return gear_ratios[clamp(gear - 1, 0, gear_ratios.size() - 1)] * final_drive


func _read_input() -> void:
	var target_throttle: float = Input.get_action_strength("accelerate")
	var target_brake: float = Input.get_action_strength("brake")
	throttle = move_toward(throttle, target_throttle, 4.0 * get_physics_process_delta_time())
	brake_input = move_toward(brake_input, target_brake, 6.0 * get_physics_process_delta_time())
	var target_steer: float = Input.get_axis("steer_right", "steer_left")
	if target_steer == 0.0:
		target_steer = Input.get_axis("ui_right", "ui_left") * -1.0
	_steer = move_toward(_steer, target_steer * 0.5, steer_speed * get_physics_process_delta_time())
	steer_input = _steer
	handbrake = Input.is_action_pressed("handbrake")


func _update_visuals() -> void:
	if _wheel_nodes.is_empty() or _model == null:
		return
	for i in mini(_wheel_nodes.size(), wheels.size()):
		var node: Node3D = _wheel_nodes[i]
		if node == null:
			continue
		var w: WheelData = wheels[i]
		# Рыскание — поворот колеса, качение — вокруг оси X в его же
		# системе координат. Порядок YXZ повторяет поведение настоящей стойки.
		var yaw: float = w.steer_angle if w.steerable else 0.0
		var spin: float = w.spin_angle()
		node.rotation_order = Node3D.ROTATION_ORDER_YXZ
		node.rotation = Vector3(0.0, yaw, 0.0)
		# Прокрутка колеса вокруг собственной оси автомобиля (X).
		node.rotation.x = spin
		var base: Vector3 = _wheel_base[i] if i < _wheel_base.size() else Vector3.ZERO
		node.position = base + Vector3.UP * (w.compression * 0.35)


## Вернуть машину на дорогу: позиция и поворот по трансформу.
func respawn(xform: Transform3D) -> void:
	global_transform = Transform3D(xform.basis, xform.origin + Vector3.UP * 0.75)
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	_steer = 0.0
	throttle = 0.0
	brake_input = 0.0
	for w in wheels:
		w.angular_speed = 0.0
		w.compression = 0.0
