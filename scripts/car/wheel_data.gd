class_name WheelData
extends RefCounted
## Расчёт одного колеса: подвеска (Raycast), сцепление шины, вращение.
##
## Физика в духе Pacejka: продольная и поперечная силы по упрощённой
## кривой скольжения, нагрузка перераспределяется через точку контакта.
## Один экземпляр на колесо, живёт внутри VehicleBody.

## Точка крепления (верх стойки) в локальных координатах машины.
var mount: Vector3 = Vector3.ZERO
## Максимальное сжатие подвески, м.
var rest_length: float = 0.34
## Радиус колеса, м.
var radius: float = 0.34
## Жёсткость пружины, Н/м.
var stiffness: float = 42000.0
## Затухание амортизатора, Н·с/м.
var damping: float = 3400.0
## Жёсткость стабилизатора поперечной устойчивости, Н/м.
var anti_roll: float = 9000.0
## Максимальный угол поворота, рад.
var max_steer: float = 0.55
## Влияние газа на колесо (1.0 = ведущее).
var drive_factor: float = 0.0
## Тормозное усилие колеса (доля от общего).
var brake_factor: float = 1.0
## Может ли колесо поворачиваться.
var steerable: bool = false
## Коэффициент трения шины.
var grip: float = 1.55
## Сопротивление качению.
var rolling_resistance: float = 0.016

# --- состояние, обновляется каждый физический тик ---
var compression: float = 0.0
var contact: bool = false
var contact_point: Vector3 = Vector3.ZERO
var contact_normal: Vector3 = Vector3.UP
var suspension_force: float = 0.0
var slip_ratio: float = 0.0
var slip_angle: float = 0.0
var angular_speed: float = 0.0
var steer_angle: float = 0.0

var _spin: float = 0.0
var _prev_compression: float = 0.0


## Вертикальная нагрузка на пятно контакта, Н.
func load_force() -> float:
	return maxf(suspension_force, 0.0)


## Обновление подвески по лучу. Возвращает true при контакте.
func update_suspension(
	space: PhysicsDirectSpaceState3D,
	car_transform: Transform3D,
	up: Vector3,
	dt: float
) -> bool:
	var origin: Vector3 = car_transform * mount
	var down: Vector3 = -up
	var hit: Dictionary = space.intersect_ray(PhysicsRayQueryParameters3D.create(
		origin, origin + down * (rest_length + radius)
	))

	_prev_compression = compression
	contact = not hit.is_empty()

	if contact:
		contact_point = hit["position"]
		contact_normal = hit["normal"]
		var distance: float = origin.distance_to(contact_point)
		compression = clampf(rest_length + radius - distance, 0.0, rest_length)
	else:
		compression = 0.0
		contact_normal = up
		suspension_force = 0.0
		return false

	var compression_velocity: float = (compression - _prev_compression) / maxf(dt, 0.0001)
	var spring: float = compression * stiffness
	var damper: float = compression_velocity * damping
	suspension_force = maxf(spring + damper, 0.0)
	return true


## Сила в пятне контакта с учётом скольжения. Возвращает силу в мире.
func tyre_force(
	velocity: Vector3,
	forward: Vector3,
	right: Vector3,
	engine_torque: float,
	brake: float,
	dt: float
) -> Vector3:
	if not contact:
		# колесо в воздухе — только инерция вращения
		angular_speed = lerpf(angular_speed, 0.0, 1.0 - exp(-0.4 * dt))
		return Vector3.ZERO

	var normal_load: float = load_force()
	var max_friction: float = grip * normal_load

	# Скорость точки контакта относительно земли.
	var point_velocity: Vector3 = velocity + right.cross(contact_point)
	var v_long: float = point_velocity.dot(forward)
	var v_lat: float = point_velocity.dot(right)

	# Продольное скольжение: скорость колеса против скорости машины.
	var wheel_surface_speed: float = angular_speed * radius
	var denom: float = maxf(absf(v_long), 2.0)
	slip_ratio = (wheel_surface_speed - v_long) / denom

	# Поперечное скольжение (угол увода).
	slip_angle = atan2(v_lat, maxf(absf(v_long), 1.4))

	# Упрощённая кривая Pacejka: пик при небольшом скольжении, затем спад.
	var fx: float = _pacejka(slip_ratio, 9.0, 1.9) * max_friction
	var fy: float = _pacejka(slip_angle, 7.0, 1.75) * max_friction

	# Комбинированное скольжение: круг трения.
	var magnitude: float = sqrt(fx * fx + fy * fy)
	if magnitude > max_friction and magnitude > 0.001:
		var scale: float = max_friction / magnitude
		fx *= scale
		fy *= scale

	# Сопротивление качению.
	fx -= signf(v_long) * rolling_resistance * normal_load
	# Торможение.
	fx -= signf(v_long) * minf(absf(brake), absf(v_long) * normal_load * 2.0)

	# Раскрутка/замедление колеса от двигателя и тормоза.
	var drive_force: float = engine_torque * drive_factor
	fx += drive_force
	angular_speed += (fx * radius) * dt * 40.0
	angular_speed = clampf(angular_speed, -220.0, 220.0)
	_spin += angular_speed * dt

	return (forward * fx + right * fy)


## Кривая сцепления: пик в районе |s| = peak, затем насыщение/спад.
func _pacejka(slip: float, k: float, peak: float) -> float:
	var a: float = absf(slip)
	if a < 0.0001:
		return 0.0
	var curve: float = (2.0 * peak * a * k) / (1.0 + (a * k) * (a * k))
	return signf(slip) * minf(curve, peak + 0.15)


## Угол поворота колеса, применяется к визуальной модели.
func spin_angle() -> float:
	return _spin
