@tool
class_name ProceduralForest
extends Node3D

const TEX_LEAVES := "res://assets/textures/leaves_albedo.png"
const TEX_BARK := "res://assets/textures/bark_albedo.png"
const TEX_GRASS_BLADE := "res://assets/textures/grass_blade.png"
const SHADER_GRASS := "res://shaders/grass.gdshader"
const SHADER_FOLIAGE := "res://shaders/foliage_card.gdshader"
const TEX_LEAVES_CARD := "res://assets/textures/leaves_card.png"
const TEX_GRASS_CARD := "res://assets/textures/grass_card.png"
## Процедурный лес без внешних моделей: стволы, кроны, кусты, камни.
##
## Геометрия генерируется кодом и собирается в MultiMesh — тысячи объектов
## при малом числе вызовов отрисовки. Никаких текстур-артов: только
## шейдеры и параметры цвета.

@export_group("Деревья")
## Количество деревьев.
@export var tree_count: int = 1100
## Высота ствола, м.
@export var trunk_height: float = 4.8
## Радиус кроны, м.
@export var crown_radius: float = 2.6
## Разброс по высоте.
@export var height_jitter: float = 1.8

@export_group("Кусты и камни")
@export var bush_count: int = 700
@export var rock_count: int = 300

@export_group("Трава")
## Количество пучков травы (каждый — несколько квадов).
@export var grass_count: int = 14000
## Высота травинки, м.
@export var grass_height: float = 0.42

@export_group("Расстановка")
## Ссылка на трассу — вдоль неё идёт расстановка.
@export var track: Track
## Минимальное расстояние от дороги, м.
@export var min_distance: float = 20.0
## Максимальное расстояние, м.
@export var max_distance: float = 120.0
## Сид генератора.
@export var forest_seed: int = 424242
## Использовать только чистые (без мультяшных) материалы.
@export var realistic_only: bool = true

var _pending: bool = false

@onready var _trunks: MultiMeshInstance3D = get_node_or_null("Trunks") as MultiMeshInstance3D
@onready var _crowns: MultiMeshInstance3D = get_node_or_null("Crowns") as MultiMeshInstance3D
@onready var _bushes: MultiMeshInstance3D = get_node_or_null("Bushes") as MultiMeshInstance3D
@onready var _rocks: MultiMeshInstance3D = get_node_or_null("Rocks") as MultiMeshInstance3D
@onready var _grass: MultiMeshInstance3D = get_node_or_null("Grass") as MultiMeshInstance3D


func _ready() -> void:
	if track == null:
		track = _find_track()

	if track == null:
		_fail("трасса не найдена")
		return

	# Трасса могла построиться раньше нас (порядок _ready не гарантирован).
	if track.is_built():
		build()
	else:
		# Иначе ждём сигнала — строим ровно один раз.
		_pending = true
		track.built.connect(_on_track_built, CONNECT_ONE_SHOT)


## Ищем трассу: сам узел-родитель или сосед сцены.
func _find_track() -> Track:
	var parent: Node = get_parent()
	if parent is Track:
		return parent as Track
	var sibling: Node = get_node_or_null("../Track")
	if sibling is Track:
		return sibling as Track
	return null


func _on_track_built() -> void:
	if _pending:
		_pending = false
		build()


func _fail(reason: String) -> void:
	push_error("ProceduralForest: " + reason)


## Пересобрать лес.
func build() -> void:
	if track == null:
		track = _find_track()
	if track == null or not track.is_built():
		_fail("трасса не построена")
		return

	var rng := RandomNumberGenerator.new()
	rng.seed = forest_seed

	_build_trunks(rng)
	_build_crowns(rng)
	_build_bushes(rng)
	_build_rocks(rng)
	_build_grass(rng)


## Случайная точка у трассы на заданном расстоянии.
func _sample(rng: RandomNumberGenerator, min_d: float, max_d: float) -> Vector3:
	var t: float = rng.randf()
	var xform: Transform3D = track.sample_at(t)
	var side: Vector3 = xform.basis.x
	var sign_side: float = -1.0 if rng.randf() < 0.5 else 1.0
	var dist: float = rng.randf_range(min_d, max_d)
	# Небольшой сдвиг вдоль трассы, чтобы не выстраивалось в идеальные полосы.
	var along: Vector3 = -xform.basis.z * rng.randf_range(-3.0, 3.0)
	return xform.origin + side * dist * sign_side + along


func _build_trunks(rng: RandomNumberGenerator) -> void:
	if _trunks == null:
		return

	var mesh := CylinderMesh.new()
	mesh.top_radius = 0.10
	mesh.bottom_radius = 0.22
	mesh.height = 1.0
	mesh.radial_segments = 6
	mesh.rings = 1

	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.85, 0.80, 0.72)
	mat.albedo_texture = load(TEX_BARK)
	mat.uv1_scale = Vector3(2.0, 1.2, 2.0)
	mat.roughness = 0.94
	mat.metallic = 0.0
	mesh.material = mat

	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = tree_count

	for i in tree_count:
		var pos: Vector3 = _sample(rng, min_distance, max_distance)
		var h: float = trunk_height + rng.randf_range(-height_jitter, height_jitter)
		var scale: float = rng.randf_range(0.8, 1.35)
		var basis := Basis(Vector3.UP, rng.randf() * TAU)
		basis = basis.scaled(Vector3(scale, h, scale))
		mm.set_instance_transform(i, Transform3D(basis, pos + Vector3.UP * h * 0.5))

	_trunks.multimesh = mm
	_trunks.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON


func _build_crowns(rng: RandomNumberGenerator) -> void:
	if _crowns == null:
		return

	# Крона из 6 карт листвы, повёрнутых в разные стороны: с любого
	# ракурса видна листва, силуэт рваный, полигонов — 12 на дерево.
	var card: ArrayMesh = _make_foliage_card_mesh(1.0)
	var material := ShaderMaterial.new()
	material.shader = load(SHADER_FOLIAGE)
	material.set_shader_parameter("card_tex", load(TEX_LEAVES_CARD))
	material.set_shader_parameter("alpha_scissor", 0.38)
	material.set_shader_parameter("translucency", 0.55)
	material.set_shader_parameter("depth_shading", 0.45)
	material.set_shader_parameter("ambient_boost", 0.10)
	card.surface_set_material(0, material)

	var cards_per_tree: int = 10
	var total: int = tree_count * cards_per_tree
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = card
	mm.instance_count = total

	var idx: int = 0
	for i in tree_count:
		var pos: Vector3 = _sample(rng, min_distance, max_distance)
		var h: float = trunk_height + rng.randf_range(-height_jitter, height_jitter)
		var cr: float = crown_radius * rng.randf_range(0.8, 1.35)
		var crown_center: Vector3 = pos + Vector3.UP * (h * 0.82)

		# Свой оттенок на дерево
		var hue: float = rng.randf_range(-0.10, 0.10)
		var tree_tint := Color(
			clampf(0.88 + hue, 0.65, 1.0),
			clampf(0.95 + hue * 0.4, 0.75, 1.0),
			clampf(0.82 - hue, 0.6, 1.0)
		)

		for j in cards_per_tree:
			# Карты распределены по сфере, с наклоном — крона объёмная
			var yaw: float = rng.randf() * TAU
			var pitch: float = rng.randf_range(-0.7, 0.7)
			# Карты по объёму шара: часть в центре, часть по оболочке
			var dir := Vector3(
				rng.randf_range(-1.0, 1.0),
				rng.randf_range(-0.55, 1.0),
				rng.randf_range(-1.0, 1.0)
			).normalized()
			var spread: float = cr * rng.randf_range(0.0, 0.62)
			var offset: Vector3 = dir * spread
			var s: float = cr * rng.randf_range(1.35, 2.0)
			var basis := Basis(Vector3.UP, yaw)
			basis = basis.rotated(basis.x, pitch)
			basis = basis.scaled(Vector3(s, s * 1.05, s))
			mm.set_instance_transform(idx, Transform3D(basis, crown_center + offset))
			var dark: float = 0.78 + rng.randf_range(0.0, 0.22)
			mm.set_instance_color(idx, Color(tree_tint.r * dark, tree_tint.g * dark, tree_tint.b * dark))
			idx += 1

	_crowns.multimesh = mm
	_crowns.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON


## Квад с UV 0..1 для карт листвы и травы.
func _make_foliage_card_mesh(size: float) -> ArrayMesh:
	var h: float = size * 0.5
	var verts := PackedVector3Array([
		Vector3(-h, -h, 0), Vector3(h, -h, 0), Vector3(h, h, 0), Vector3(-h, h, 0),
	])
	var normals := PackedVector3Array([
		Vector3(0, 0, 1), Vector3(0, 0, 1), Vector3(0, 0, 1), Vector3(0, 0, 1),
	])
	var uv := PackedVector2Array([
		Vector2(0, 1), Vector2(1, 1), Vector2(1, 0), Vector2(0, 0),
	])
	var idx := PackedInt32Array([0, 1, 2, 0, 2, 3])
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uv
	arrays[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


func _build_bushes(rng: RandomNumberGenerator) -> void:
	if _bushes == null:
		return

	var sphere := SphereMesh.new()
	sphere.radius = 1.0
	sphere.height = 1.1
	sphere.radial_segments = 8
	sphere.rings = 5

	var material := StandardMaterial3D.new()
	material.albedo_color = Color(1.0, 1.0, 1.0)
	material.albedo_texture = load(TEX_LEAVES)
	material.uv1_scale = Vector3(1.6, 1.6, 1.6)
	material.roughness = 0.92
	material.backlight_enabled = true
	material.backlight = Color(0.30, 0.42, 0.14)
	sphere.material = material

	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = sphere
	mm.instance_count = bush_count

	for i in bush_count:
		var pos: Vector3 = _sample(rng, min_distance * 0.5, max_distance * 0.6)
		var s: float = rng.randf_range(0.5, 1.5)
		var basis := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(s, s * 0.7, s))
		mm.set_instance_transform(i, Transform3D(basis, pos + Vector3.UP * s * 0.4))

	_bushes.multimesh = mm
	_bushes.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON


func _build_rocks(rng: RandomNumberGenerator) -> void:
	if _rocks == null:
		return

	var sphere := SphereMesh.new()
	sphere.radius = 1.0
	sphere.height = 1.4
	sphere.radial_segments = 7
	sphere.rings = 4

	var material := StandardMaterial3D.new()
	material.albedo_color = Color(0.30, 0.29, 0.27)
	material.roughness = 0.93
	material.metallic = 0.0
	sphere.material = material

	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = sphere
	mm.instance_count = rock_count

	for i in rock_count:
		var pos: Vector3 = _sample(rng, min_distance * 0.4, max_distance * 0.7)
		var s: float = rng.randf_range(0.4, 2.4)
		# Неровное сжатие по осям — камень не выглядит шаром.
		var basis := Basis(Vector3.UP, rng.randf() * TAU)
		basis = basis.scaled(Vector3(
			s * rng.randf_range(0.7, 1.3),
			s * rng.randf_range(0.4, 0.8),
			s * rng.randf_range(0.7, 1.3)
		))
		mm.set_instance_transform(i, Transform3D(basis, pos + Vector3.UP * s * 0.15))

	_rocks.multimesh = mm
	_rocks.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON


func _build_grass(rng: RandomNumberGenerator) -> void:
	if _grass == null:
		return

	# Дёрн: карты травы, повёрнутые в разные стороны. Плотный покров
	# без «колючек» и с нормальной глубиной.
	var card: ArrayMesh = _make_foliage_card_mesh(1.0)

	var grass_mat := ShaderMaterial.new()
	grass_mat.shader = load(SHADER_GRASS)
	grass_mat.set_shader_parameter("blade_tex", load(TEX_GRASS_CARD))
	grass_mat.set_shader_parameter("alpha_scissor", 0.30)
	grass_mat.set_shader_parameter("wind_strength", 0.10)
	grass_mat.set_shader_parameter("wind_speed", 1.6)
	grass_mat.set_shader_parameter("translucency", 0.55)
	card.surface_set_material(0, grass_mat)

	# Две карты на пучок крест-накрест — объём с любого ракурса
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = card
	mm.instance_count = grass_count * 2

	var idx: int = 0
	for i in grass_count:
		# Трава растёт вплотную к дороге и дальше в поле
		var pos: Vector3 = _sample(rng, 6.4, min_distance + 45.0)
		var s: float = grass_height * rng.randf_range(1.6, 3.0)
		var base_yaw: float = rng.randf() * TAU
		var shade: float = rng.randf_range(0.72, 1.08)

		for k in 2:
			var yaw: float = base_yaw + float(k) * PI * 0.5
			var basis := Basis(Vector3.UP, yaw).scaled(Vector3(s, s, s))
			# Карта стоит на земле: сдвигаем на половину высоты
			var origin: Vector3 = pos + Vector3.UP * (s * 0.45)
			mm.set_instance_transform(idx, Transform3D(basis, origin))
			mm.set_instance_color(idx, Color(shade, shade, shade))
			idx += 1

	_grass.multimesh = mm
	_grass.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


