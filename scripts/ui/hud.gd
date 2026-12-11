extends CanvasLayer
## HUD: спидометр, тахометр, передача, текущее время круга.

const SPEED_MAX := 260.0
const RPM_MAX := 8000.0
const ARC_START := 135.0
const ARC_END := 405.0

@export var vehicle: Vehicle

var _speed: float = 0.0
var _rpm: float = 0.0
var _gear: int = 1
var _lap_time: float = 0.0
var _best_time: float = INF
var _checkpoints: int = 0
var _lap: int = 1

var _speed_label: Label
var _gear_label: Label
var _time_label: Label
var _best_label: Label
var _hint: Label
var _gauge: Control
var _speedo_fill: Control
var _rpm_fill: Control
var _hints: VBoxContainer


func _ready() -> void:
	_build()


func _build() -> void:
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)

	_gauge = _make_gauge()
	root.add_child(_gauge)

	# Спидометр: цифры по центру
	_speed_label = Label.new()
	_speed_label.add_theme_font_size_override("font_size", 76)
	_speed_label.add_theme_color_override("font_color", Color(0.95, 0.96, 1.0))
	_speed_label.add_theme_constant_override("outline_size", 8)
	_speed_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.55))
	_speed_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_speed_label.text = "0"
	_gauge.add_child(_speed_label)
	_speed_label.set_anchors_preset(Control.PRESET_CENTER)
	_speed_label.position = Vector2(-110, -46)
	_speed_label.size = Vector2(220, 90)

	var unit := Label.new()
	unit.text = "км/ч"
	unit.add_theme_font_size_override("font_size", 22)
	unit.add_theme_color_override("font_color", Color(0.6, 0.65, 0.75))
	unit.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_gauge.add_child(unit)
	unit.set_anchors_preset(Control.PRESET_CENTER)
	unit.position = Vector2(-110, 34)
	unit.size = Vector2(220, 30)

	_gear_label = Label.new()
	_gear_label.add_theme_font_size_override("font_size", 40)
	_gear_label.add_theme_color_override("font_color", Color(1.0, 0.72, 0.25))
	_gear_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_gear_label.text = "1"
	_gauge.add_child(_gear_label)
	_gear_label.set_anchors_preset(Control.PRESET_CENTER)
	_gear_label.position = Vector2(-110, 96)
	_gear_label.size = Vector2(220, 50)

	# Таймеры в левом верхнем углу
	_time_label = _make_text_label(30, Color(0.92, 0.94, 1.0))
	_time_label.text = "0:00.000"
	root.add_child(_time_label)
	_time_label.set_anchors_preset(Control.PRESET_TOP_LEFT)
	_time_label.position = Vector2(48, 36)

	_best_label = _make_text_label(20, Color(0.62, 0.78, 1.0))
	_best_label.text = "лучший: --:--.---"
	root.add_child(_best_label)
	_best_label.set_anchors_preset(Control.PRESET_TOP_LEFT)
	_best_label.position = Vector2(48, 78)

	# Подсказки по управлению (можно свернуть)
	_hints = VBoxContainer.new()
	root.add_child(_hints)
	_hints.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	_hints.position = Vector2(48, -170)
	_hints.add_theme_constant_override("separation", 2)

	var hint_texts: Array[String] = [
		"W/S — газ и тормоз",
		"A/D — руль",
		"Пробел — ручник",
		"R — перевернуть машину",
		"C — сменить камеру",
		"F — дождь",
	]
	for t in hint_texts:
		var lbl := Label.new()
		lbl.text = t
		lbl.add_theme_font_size_override("font_size", 15)
		lbl.add_theme_color_override("font_color", Color(0.7, 0.74, 0.82, 0.75))
		_hints.add_child(lbl)


func _make_gauge() -> Control:
	var gauge := Control.new()
	gauge.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	gauge.position = Vector2(-300, -300)
	gauge.size = Vector2(260, 260)
	gauge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	gauge.draw.connect(_draw_gauge)
	return gauge


func _make_text_label(font_size: int, color: Color) -> Label:
	var lbl := Label.new()
	lbl.add_theme_font_size_override("font_size", font_size)
	lbl.add_theme_color_override("font_color", color)
	lbl.add_theme_constant_override("outline_size", 5)
	lbl.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.5))
	return lbl


func _process(delta: float) -> void:
	if vehicle == null:
		return
	_speed = lerpf(_speed, vehicle.speed_kmh, 1.0 - exp(-12.0 * delta))
	_rpm = vehicle.rpm
	_gear = vehicle.gear

	_speed_label.text = "%d" % int(round(_speed))
	_gear_label.text = str(_gear)

	_lap_time += delta
	_time_label.text = _format_time(_lap_time)
	if _best_time < INF:
		_best_label.text = "лучший: %s" % _format_time(_best_time)

	_gauge.queue_redraw()


func _draw_gauge() -> void:
	if _gauge == null:
		return
	var center: Vector2 = _gauge.size * 0.5
	var radius: float = _gauge.size.x * 0.5

	# Подложка
	_gauge.draw_circle(center, radius - 4.0, Color(0.03, 0.04, 0.06, 0.62))

	# Дуга скорости
	var speed_ratio: float = clampf(_speed / SPEED_MAX, 0.0, 1.0)
	var speed_bg := Color(0.15, 0.2, 0.3, 0.8)
	var speed_fg := Color(0.25, 0.85, 1.0, 0.95)
	_draw_arc_ring(center, radius - 16.0, 16.0, speed_ratio, speed_bg, speed_fg)

	# Дуга оборотов (внутренняя)
	var rpm_ratio: float = clampf(_rpm / RPM_MAX, 0.0, 1.0)
	var rpm_color: Color = Color(0.25, 0.95, 0.55)
	if rpm_ratio > 0.82:
		rpm_color = Color(1.0, 0.35, 0.2)
	elif rpm_ratio > 0.65:
		rpm_color = Color(1.0, 0.78, 0.25)
	_draw_arc_ring(center, radius - 40.0, 8.0, rpm_ratio, Color(0.12, 0.16, 0.22, 0.7), rpm_color)

	# Деления
	for i in 13:
		var t: float = float(i) / 12.0
		var angle: float = deg_to_rad(lerpf(ARC_START, ARC_END, t))
		var dir := Vector2(cos(angle), sin(angle))
		var inner: Vector2 = center + dir * (radius - 4.0)
		var outer: Vector2 = center + dir * (radius + 2.0)
		_gauge.draw_line(inner, outer, Color(0.45, 0.52, 0.65, 0.55), 1.5)


func _draw_arc_ring(
	center: Vector2,
	radius: float,
	width: float,
	ratio: float,
	bg: Color,
	fg: Color
) -> void:
	var steps := 64
	# Фон
	for i in steps:
		var a0: float = deg_to_rad(lerpf(ARC_START, ARC_END, float(i) / steps))
		var a1: float = deg_to_rad(lerpf(ARC_START, ARC_END, float(i + 1) / steps))
		_gauge.draw_arc(center, radius, a0, a1, 4, bg, width, true)
	# Заполнение
	var filled: int = int(float(steps) * ratio)
	for i in filled:
		var a0: float = deg_to_rad(lerpf(ARC_START, ARC_END, float(i) / steps))
		var a1: float = deg_to_rad(lerpf(ARC_START, ARC_END, float(i + 1) / steps))
		_gauge.draw_arc(center, radius, a0, a1, 4, fg, width, true)


func _format_time(t: float) -> String:
	var minutes: int = int(t) / 60
	var seconds: float = fmod(t, 60.0)
	return "%d:%06.3f" % [minutes, seconds]


func set_lap_time(t: float) -> void:
	_lap_time = t


func set_best_time(t: float) -> void:
	_best_time = t
