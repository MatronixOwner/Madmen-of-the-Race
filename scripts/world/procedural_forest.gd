@tool
class_name ProceduralForest
extends Node3D

const TEX_LEAVES := "res://assets/textures/leaves_albedo.png"
const TEX_BARK := "res://assets/textures/bark_albedo.png"
const TEX_GRASS_BLADE := "res://assets/textures/grass_blade.png"
const SHADER_GRASS := "res://shaders/grass.gdshader"
## Процедурный лес без внешних моделей: стволы, кроны, кусты, камни.
##
## Геометрия генерируется кодом и собирается в MultiMesh — тысячи объектов
## при малом числе вызовов отрисовки. Никаких текстур-артов: только
## шейдеры и параметры цвета.

@export_group("Деревья")
## Количество деревьев.
@export var tree_count: int = 1100
## Высота ствола, м.
@export var trunk_height: float = 4.2
## Радиус кроны, м.
@export var crown_radius: float = 1.9
## Разброс по высоте.
@export var height_jitter: float = 1.8

@export_group("Кусты и камни")
@export var bush_count: int = 700
@export var rock_count: int = 300

@export_group("Трава")
## Количество пучков травы (каждый — несколько квадов).
@export var grass_count: int = 9000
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
	mesh.top_radius = 0.075
	mesh.bottom_radius = 0.16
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

	# Крона — не сфера, а «комок»: сфера с шумовым смещением вершин
	# даёт рваный силуэт, похожий на живую листву.
	var meshes: Array[Mesh] = []
	var seed_offsets: Array[Vector3] = [
		Vector3(0, 0, 0), Vector3(0.55, -0.35, 0.2), Vector3(-0.5, -0.28, -0.25),
		Vector3(0.18, 0.42, -0.38), Vector3(-0.28, 0.32, 0.42),
		Vector3(0.42, 0.15, 0.38), Vector3(-0.45, 0.12, 0.3),
	]
	for i in seed_offsets.size():
		meshes.append(_make_leaf_clump(1.0, i * 37))

	var material := StandardMaterial3D.new()
	material.albedo_color = Color(0.62, 0.78, 0.42)
	material.albedo_texture = load(TEX_LEAVES)
	material.uv1_scale = Vector3(2.2, 2.2, 2.2)
	material.roughness = 0.92
	material.metallic = 0.0
	material.backlight_enabled = true
	material.backlight = Color(0.22, 0.30, 0.10)
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	# Вершинные цвета дают затенение внутри кроны и разброс между деревьями
	material.vertex_color_use_as_albedo = true
	# Мягкая подсветка внутри кроны: без неё листва проваливается в чёрный
	material.emission_enabled = true
	material.emission = Color(0.055, 0.085, 0.030)
	material.emission_energy_multiplier = 1.0
	for m in meshes:
		m.surface_set_material(0, material)

	var total: int = tree_count * meshes.size()
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = meshes[0]
	mm.instance_count = total

	var idx: int = 0
	for i in tree_count:
		var pos: Vector3 = _sample(rng, min_distance, max_distance)
		var h: float = trunk_height + rng.randf_range(-height_jitter, height_jitter)
		var cr: float = crown_radius * rng.randf_range(0.75, 1.3)
		# Верхушка кроны — на высоте ствола минус небольшая посадка.
		var crown_center: Vector3 = pos + Vector3.UP * (h * 0.92)
		# Каждое дерево чуть своего оттенка — лес не выглядит крашеным
		var hue_shift: float = rng.randf_range(-0.12, 0.12)
		var tree_tint := Color(
			clampf(0.85 + hue_shift, 0.6, 1.0),
			clampf(0.92 + hue_shift * 0.4, 0.7, 1.0),
			clampf(0.80 - hue_shift, 0.6, 1.0)
		)
		for j in meshes.size():
			var off: Vector3 = seed_offsets[j] * cr
			var s: float = cr * rng.randf_range(0.55, 0.85)
			var basis := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(s, s * 0.95, s))
			mm.set_instance_transform(idx, Transform3D(basis, crown_center + off))
			# Нижние комки кроны темнее — имитация затенения
			var depth: float = 0.62 + 0.38 * clampf(0.5 + off.y / maxf(cr, 0.001) * 0.5, 0.0, 1.0)
			mm.set_instance_color(idx, Color(
				tree_tint.r * depth, tree_tint.g * depth, tree_tint.b * depth
			))
			idx += 1

	_crowns.multimesh = mm
	_crowns.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON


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

	# Пучок травы: несколько наклонных квадов, скрещённых крест-накрест.
	var mesh := _make_grass_clump_mesh()

	var grass_mat := ShaderMaterial.new()
	grass_mat.shader = load(SHADER_GRASS)
	grass_mat.set_shader_parameter("blade_tex", load(TEX_GRASS_BLADE))
	grass_mat.set_shader_parameter("alpha_scissor", 0.35)
	grass_mat.set_shader_parameter("wind_strength", 0.12)
	grass_mat.set_shader_parameter("translucency", 0.6)
	mesh.surface_set_material(0, grass_mat)

	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = grass_count

	for i in grass_count:
		var pos: Vector3 = _sample(rng, 8.0, min_distance + 30.0)
		var s: float = rng.randf_range(0.7, 1.5)
		var basis := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(s, s, s))
		mm.set_instance_transform(i, Transform3D(basis, pos))

	_grass.multimesh = mm
	_grass.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


## Комок листвы: сфера, у которой вершины смещены шумом.
## smooth_normals выключен — грани дают «листовую» фактуру в свете.
func _make_leaf_clump(radius: float, seed: int) -> ArrayMesh:
	var sphere := SphereMesh.new()
	sphere.radius = radius
	sphere.height = radius * 1.5
	sphere.radial_segments = 14
	sphere.rings = 9
	# PrimitiveMesh умеет отдавать свои массивы вершин
	var arrays: Array = sphere.get_mesh_arrays()
	if arrays.is_empty():
		push_error("ProceduralForest: не удалось получить массивы сферы")
		return ArrayMesh.new()

	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	for i in verts.size():
		var v: Vector3 = verts[i]
		var dir: Vector3 = v.normalized()
		# Шум по направлению: каждый комок получает свою форму
		var n: float = sin(dir.x * 7.1 + seed) * cos(dir.y * 6.3 - seed * 0.7) \
			* sin(dir.z * 8.7 + seed * 1.3)
		var bump: float = 1.0 + n * 0.28 + rng.randf_range(-0.06, 0.06)
		verts[i] = dir * radius * bump * (1.0 if v.y >= 0.0 else 0.82)
	arrays[Mesh.ARRAY_VERTEX] = verts

	# Пересчитать нормали после искажения
	var normals := PackedVector3Array()
	normals.resize(verts.size())
	for i in verts.size():
		normals[i] = verts[i].normalized()
	arrays[Mesh.ARRAY_NORMAL] = normals

	var out := ArrayMesh.new()
	out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return out


## Меш пучка травы: три скрещённых квада с сужением кверху.
func _make_grass_clump_mesh() -> ArrayMesh:
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	var uv := PackedVector2Array()

	var h: float = grass_height
	var w: float = 0.10

	for k in 3:
		var angle: float = float(k) * PI / 3.0
		var dir := Vector3(cos(angle), 0.0, sin(angle)) * w
		var base_index: int = verts.size()

		# Четыре вершины: сужаемся кверху.
		verts.append(-dir)
		verts.append(dir)
		verts.append(dir * 0.35 + Vector3.UP * h)
		verts.append(-dir * 0.35 + Vector3.UP * h)

		var n := Vector3(sin(angle), 0.35, -cos(angle)).normalized()
		for _i in 4:
			normals.append(n)
		# Низ темнее, верх светлее — без текстур.
		colors.append(Color(0.65, 0.70, 0.55))
		colors.append(Color(0.65, 0.70, 0.55))
		colors.append(Color(1.12, 1.18, 0.95))
		colors.append(Color(1.12, 1.18, 0.95))
		uv.append(Vector2(0, 1))
		uv.append(Vector2(1, 1))
		uv.append(Vector2(1, 0))
		uv.append(Vector2(0, 0))

		indices.append_array([
			base_index, base_index + 1, base_index + 2,
			base_index, base_index + 2, base_index + 3,
		])

	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_TEX_UV] = uv
	arrays[Mesh.ARRAY_INDEX] = indices

	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh
