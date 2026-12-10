class_name CameraRig
extends Node3D
## Камера от третьего лица с инерцией, сменой ракурсов,
## FOV-эффектом скорости и лёгкой тряской.

enum Mode { CHASE, HOOD, DRIFT, BUMPER, ORBIT }

@export_group("Следование")
## Цель, за которой следит камера.
@export var target: Vehicle
## Жёсткость следования (больше — резче).
@export var follow_stiffness: float = 7.5
## Сглаживание поворота камеры.
@export var rotation_stiffness: float = 4.2
## Высота камеры над машиной.
@export var height: float = 1.55
## Дистанция сзади.
@export var distance: float = 5.4

@export_group("Ракурсы")
@export var mode: Mode = Mode.CHASE
## Смещение для ракурса от капота.
@export var hood_offset: Vector3 = Vector3(0.0, 1.18, -0.15)
## Смещение для бампера.
@export var bumper_offset: Vector3 = Vector3(0.0, 0.55, -2.1)

@export_group("Эффекты")
## Базовый угол обзора.
@export var base_fov: float = 72.0
## Прирост FOV на максимальной скорости.
@export var speed_fov: float = 16.0
## Скорость, при которой FOV максимален, км/ч.
@export var max_speed_kmh: float = 220.0
## Сила тряски на высокой скорости.
@export var shake_amount: float = 0.035
## Наклон камеры в поворотах.
@export var roll_amount: float = 2.4
## Сдвиг камеры от бокового ускорения.
@export var lateral_sway: float = 0.5

var _velocity_smooth: Vector3 = Vector3.ZERO
var _look_target: Vector3 = Vector3.ZERO
var _shake_time: float = 0.0

@onready var _spring: SpringArm3D = get_node_or_null("SpringArm3D") as SpringArm3D
@onready var _camera: Camera3D = get_node_or_null("SpringArm3D/Camera3D") as Camera3D


func _ready() -> void:
	top_level = true
	if _spring != null:
		_spring.spring_length = distance
		# Исключаем кузов машины, чтобы камера не цеплялась за него.
		if target is CollisionObject3D:
			_spring.add_excluded_object((target as CollisionObject3D).get_rid())


func _physics_process(delta: float) -> void:
	if target == null:
		return

	match mode:
		Mode.HOOD:
			_update_hood(delta)
		Mode.BUMPER:
			_update_bumper(delta)
		Mode.ORBIT:
			_update_orbit(delta)
		_:
			_update_chase(delta)


func cycle_mode() -> void:
	mode = ((mode + 1) % Mode.size()) as Mode


func _update_chase(delta: float) -> void:
	var car_xform: Transform3D = target.global_transform
	var car_velocity: Vector3 = target.linear_velocity
	var speed_ratio: float = clampf(target.speed_kmh / max_speed_kmh, 0.0, 1.2)

	# Направление взгляда: смесь направления кузова и вектора скорости.
	var forward: Vector3 = -car_xform.basis.z
	var vel_dir: Vector3 = car_velocity.normalized() if car_velocity.length() > 3.0 else forward
	var blend: float = clampf(car_velocity.length() / 30.0, 0.0, 0.6)
	var look_dir: Vector3 = forward.lerp(vel_dir, blend).normalized()

	# Желаемая позиция позади машины.
	var desired: Vector3 = car_xform.origin - look_dir * distance + Vector3.UP * height
	# Боковое смещение от бокового ускорения — эффект "заноса".
	var right: Vector3 = car_xform.basis.x
	var lateral_vel: float = car_velocity.dot(right)
	desired += right * clampf(lateral_vel * lateral_sway * 0.06, -1.6, 1.6)

	global_position = global_position.lerp(desired, 1.0 - exp(-follow_stiffness * delta))

	# Смотрим чуть вперёд машины.
	_look_target = car_xform.origin + look_dir * 6.0 + Vector3.UP * 1.0
	var to_target: Vector3 = (_look_target - global_position).normalized()
	var up_ref: Vector3 = car_xform.basis.y
	# Наклон в поворотах.
	var steer: float = target.steer_input
	var roll: float = -steer * roll_amount * speed_ratio * 0.01
	var basis: Basis = Basis.looking_at(to_target, up_ref)
	basis = basis.rotated(basis.z, roll)

	var current_q: Quaternion = global_transform.basis.get_rotation_quaternion()
	var target_q: Quaternion = basis.get_rotation_quaternion()
	var new_q: Quaternion = current_q.slerp(target_q, 1.0 - exp(-rotation_stiffness * delta))
	global_transform.basis = Basis(new_q)

	_update_fov(speed_ratio)
	_apply_shake(delta, speed_ratio)


func _update_hood(delta: float) -> void:
	var car: Transform3D = target.global_transform
	var desired: Vector3 = car * hood_offset
	global_position = global_position.lerp(desired, 1.0 - exp(-24.0 * delta))
	var look: Vector3 = (car * (hood_offset + Vector3(0, 0.02, -12))).origin
	global_transform.basis = Basis.looking_at((look - global_position).normalized(), car.basis.y)
	_update_fov(clampf(target.speed_kmh / max_speed_kmh, 0.0, 1.2))
	_apply_shake(delta, 0.6)


func _update_bumper(delta: float) -> void:
	var car: Transform3D = target.global_transform
	var desired: Vector3 = car * bumper_offset
	global_position = global_position.lerp(desired, 1.0 - exp(-30.0 * delta))
	var look: Vector3 = (car * (bumper_offset + Vector3(0, 0, -14))).origin
	global_transform.basis = Basis.looking_at((look - global_position).normalized(), car.basis.y)
	_update_fov(clampf(target.speed_kmh / max_speed_kmh, 0.0, 1.2))
	_apply_shake(delta, 0.9)


func _update_orbit(delta: float) -> void:
	var car: Transform3D = target.global_transform
	var angle: float = Time.get_ticks_msec() * 0.00035
	var offset := Vector3(cos(angle), 0.42, sin(angle)) * 7.5
	global_position = global_position.lerp(car.origin + offset, 1.0 - exp(-6.0 * delta))
	global_transform.basis = Basis.looking_at(
		(car.origin + Vector3.UP * 0.8 - global_position).normalized(), Vector3.UP
	)
	if _camera != null:
		_camera.fov = lerpf(_camera.fov, base_fov, 1.0 - exp(-4.0 * delta))


func _update_fov(speed_ratio: float) -> void:
	if _camera == null:
		return
	var target_fov: float = base_fov + speed_fov * clampf(speed_ratio, 0.0, 1.0)
	_camera.fov = lerpf(_camera.fov, target_fov, 1.0 - exp(-3.0 * get_physics_process_delta_time()))


func _apply_shake(delta: float, strength: float) -> void:
	_shake_time += delta * 22.0
	var amp: float = shake_amount * strength
	var offset := Vector3(
		sin(_shake_time * 1.7) * amp,
		sin(_shake_time * 2.3 + 1.1) * amp,
		0.0
	)
	if _camera != null:
		_camera.h_offset = offset.x
		_camera.v_offset = offset.y
