@tool
class_name Track
extends Node3D
## Процедурная трасса: замкнутое кольцо из кривой, асфальт, бордюры,
## разметка, расстановка деревьев и камней.
##
## Трасса генерируется в редакторе (видно сразу) и в игре.
## Точки задаются в `control_points`, форма сглаживается кривой Catmull-Rom.

const KERB_HEIGHT := 0.14
const KERB_WIDTH := 0.55
const LINE_WIDTH := 0.18

@export_group("Форма трассы")
## Опорные точки кольца (XZ-плоскость), Y — высота.
@export var control_points: PackedVector3Array = PackedVector3Array([
	Vector3(0, 0, 0),
	Vector3(60, 0, -10),
	Vector3(120, 0, 15),
	Vector3(150, 0, 80),
	Vector3(110, 0, 140),
	Vector3(50, 0, 150),
	Vector3(-10, 0, 120),
	Vector3(-40, 0, 70),
	Vector3(-30, 0, 25),
])
## Ширина дороги, м.
@export var road_width: float = 12.0
## Плотность точек на метр.
@export var points_per_meter: float = 1.6
## Сглаживание кривой (0 — ломаная, 1 — максимум).
@export var smoothness: float = 0.85

@export_group("Покрытие")
## Шаг сетки асфальта вдоль трассы, м.
@export var asphalt_step: float = 2.0
## Ширина обочины, м.
@export var shoulder_width: float = 2.4

@export_group("Окружение")
## Сколько деревьев расставить вдоль трассы.
@export var tree_count: int = 420
## Сколько камней.
@export var rock_count: int = 120
## Минимальное расстояние от дороги до объекта, м.
@export var scenery_min_distance: float = 16.0
## Максимальное расстояние расстановки, м.
@export var scenery_max_distance: float = 90.0
## Сид генератора, чтобы расстановка была воспроизводимой.
@export var world_seed: int = 20261210

@export_group("Разметка")
## Красить края дороги.
@export var paint_edges: bool = true

var _curve_points: PackedVector3Array = PackedVector3Array()
var _total_length: float = 0.0
var _baked: bool = false


func _ready() -> void:
	rebuild()


## Полная перестройка трассы.
func rebuild() -> void:
	_curve_points = _build_curve()
	if _curve_points.size() < 4:
		return
	_total_length = _measure_length()
	_build_asphalt()
	_build_kerbs()
	_build_lines()
	_scatter_scenery()
	_build_checkpoints()
	_baked = true


## Длина трассы в метрах.
func track_length() -> float:
	return _total_length


## Точка и касательная на трассе по нормированному расстоянию 0..1.
func sample_at(t: float) -> Transform3D:
	if _curve_points.is_empty():
		return Transform3D()
	var count: int = _curve_points.size()
	var idx: float = fposmod(t, 1.0) * count
	var i: int = int(floor(idx)) % count
	var j: int = (i + 1) % count
	var f: float = idx - floor(idx)
	var pos: Vector3 = _curve_points[i].lerp(_curve_points[j], f)
	var dir: Vector3 = (_curve_points[j] - _curve_points[i]).normalized()
	return Transform3D(Basis.looking_at(dir, Vector3.UP), pos)


## Начальная позиция машины.
func spawn_transform() -> Transform3D:
	var node: Node3D = get_node_or_null("CarSpawn")
	if node != null:
		return node.global_transform
	return sample_at(0.0)


func _build_curve() -> PackedVector3Array:
	var result: PackedVector3Array = PackedVector3Array()
	var n: int = control_points.size()
	if n < 3:
		return result

	# Подсчёт плотности точек по длине сегментов.
	var total: float = 0.0
	for i in n:
		total += control_points[i].distance_to(control_points[(i + 1) % n])
	if total <= 0.0:
		return result
	var target_points: int = maxi(int(total * points_per_meter), 64)

	# Catmull-Rom по замкнутому кольцу.
	for i in n:
		var p0: Vector3 = control_points[(i - 1 + n) % n]
		var p1: Vector3 = control_points[i]
		var p2: Vector3 = control_points[(i + 1) % n]
		var p3: Vector3 = control_points[(i + 2) % n]
		var seg_len: float = p1.distance_to(p2)
		var steps: int = maxi(int(seg_len / total * target_points), 2)
		for s in steps:
			var t: float = float(s) / float(steps)
			var pos: Vector3 = _catmull_rom(p0, p1, p2, p3, t)
			result.append(pos)

	# Сглаживание: несколько проходов усреднения соседей.
	var passes: int = int(smoothness * 4.0)
	for _pass in passes:
		result = _smooth_ring(result)
	return result


func _catmull_rom(p0: Vector3, p1: Vector3, p2: Vector3, p3: Vector3, t: float) -> Vector3:
	var t2: float = t * t
	var t3: float = t2 * t
	return 0.5 * (
		(2.0 * p1)
		+ (-p0 + p2) * t
		+ (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t2
		+ (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * t3
	)


func _smooth_ring(points: PackedVector3Array) -> PackedVector3Array:
	var out: PackedVector3Array = PackedVector3Array()
	var n: int = points.size()
	out.resize(n)
	for i in n:
		var a: Vector3 = points[(i - 1 + n) % n]
		var b: Vector3 = points[i]
		var c: Vector3 = points[(i + 1) % n]
		out[i] = (a + b * 2.0 + c) * 0.25
	return out


func _measure_length() -> float:
	var total: float = 0.0
	for i in _curve_points.size():
		total += _curve_points[i].distance_to(_curve_points[(i + 1) % _curve_points.size()])
	return total


## Боковой вектор (вправо от направления движения) в точке.
func _side_at(i: int) -> Vector3:
	var n: int = _curve_points.size()
	var next: Vector3 = _curve_points[(i + 1) % n]
	var cur: Vector3 = _curve_points[i]
	var dir: Vector3 = (next - cur).normalized()
	return dir.cross(Vector3.UP).normalized()


func _build_asphalt() -> void:
	var mesh_node: MeshInstance3D = get_node_or_null("Asphalt") as MeshInstance3D
	if mesh_node == null:
		return

	# Прореживаем точки для сетки: шаг asphalt_step метров.
	var step: int = maxi(int(asphalt_step * points_per_meter), 1)
	var indices: Array[int] = []
	for i in range(0, _curve_points.size(), step):
		indices.append(i)
	if indices.size() < 3:
		return

	var half: float = road_width * 0.5
	var verts: PackedVector3Array = PackedVector3Array()
	var normals: PackedVector3Array = PackedVector3Array()
	var uvs: PackedVector2Array = PackedVector2Array()
	var tangents: PackedFloat32Array = PackedFloat32Array()

	var count: int = indices.size()
	var travelled: float = 0.0
	for k in count:
		var i: int = indices[k]
		var pos: Vector3 = _curve_points[i]
		var side: Vector3 = _side_at(i)
		if k > 0:
			travelled += pos.distance_to(_curve_points[indices[k - 1]])

		# Левая и правая кромки
		verts.append(pos - side * half)
		verts.append(pos + side * half)
		normals.append(Vector3.UP)
		normals.append(Vector3.UP)
		# UV в метрах, чтобы текстура не растягивалась на поворотах
		uvs.append(Vector2(0.0, travelled))
		uvs.append(Vector2(road_width, travelled))
		tangents.append(1.0)
		tangents.append(0.0)
		tangents.append(0.0)
		tangents.append(-1.0)
		tangents.append(1.0)
		tangents.append(0.0)
		tangents.append(0.0)
		tangents.append(-1.0)

	# Замыкание кольца: дублируем первую пару в конце
	verts.append(verts[0])
	verts.append(verts[1])
	normals.append(Vector3.UP)
	normals.append(Vector3.UP)
	uvs.append(Vector2(0.0, travelled + road_width))
	uvs.append(Vector2(road_width, travelled + road_width))
	tangents.append_array(tangents.slice(0, 8))

	var tri: PackedInt32Array = PackedInt32Array()
	for k in count:
		var a: int = k * 2
		var b: int = k * 2 + 1
		var c: int = (k + 1) * 2
		var d: int = (k + 1) * 2 + 1
		tri.append_array([a, c, b, b, c, d])

	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_TANGENT] = tangents
	arrays[Mesh.ARRAY_INDEX] = tri

	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh_node.mesh = mesh
	mesh_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	_build_asphalt_collision(verts, tri)


## Коллизия дороги: один статический тримеш по тем же вершинам.
func _build_asphalt_collision(verts: PackedVector3Array, tri: PackedInt32Array) -> void:
	var body: StaticBody3D = get_node_or_null("AsphaltBody") as StaticBody3D
	if body == null:
		body = StaticBody3D.new()
		body.name = "AsphaltBody"
		body.collision_layer = 1
		body.collision_mask = 0
		add_child(body)

	var shape_node: CollisionShape3D = body.get_node_or_null("Shape") as CollisionShape3D
	if shape_node == null:
		shape_node = CollisionShape3D.new()
		shape_node.name = "Shape"
		body.add_child(shape_node)

	var faces: PackedVector3Array = PackedVector3Array()
	faces.resize(tri.size())
	for i in tri.size():
		faces[i] = verts[tri[i]]

	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(faces)
	shape.backface_collision = true
	shape_node.shape = shape


func _build_kerbs() -> void:
	var left: MultiMeshInstance3D = get_node_or_null("Kerbs/KerbsLeft") as MultiMeshInstance3D
	var right: MultiMeshInstance3D = get_node_or_null("Kerbs/KerbsRight") as MultiMeshInstance3D
	if left == null or right == null:
		return

	var box := BoxMesh.new()
	box.size = Vector3(KERB_WIDTH, KERB_HEIGHT, 2.0)

	var material := StandardMaterial3D.new()
	material.albedo_color = Color(0.66, 0.66, 0.64)
	material.roughness = 0.72
	box.material = material

	var step_m: float = 2.0
	var n: int = _curve_points.size()
	var seg_len: float = _total_length / float(n)
	var count: int = maxi(int(_total_length / step_m), 8)

	for side_index in 2:
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = box
		mm.instance_count = count

		var sign_side: float = -1.0 if side_index == 0 else 1.0
		var offset: float = road_width * 0.5 + KERB_WIDTH * 0.5
		for k in count:
			var idx: int = int(float(k) * step_m / seg_len) % n
			var pos: Vector3 = _curve_points[idx]
			var side: Vector3 = _side_at(idx) * sign_side
			var dir: Vector3 = _curve_points[(idx + 1) % n] - pos
			if dir.length_squared() < 0.0001:
				dir = Vector3.FORWARD
			var basis: Basis = Basis.looking_at(dir.normalized(), Vector3.UP)
			mm.set_instance_transform(
				k,
				Transform3D(basis, pos + side * offset + Vector3.UP * KERB_HEIGHT * 0.5)
			)
		var target: MultiMeshInstance3D = left if side_index == 0 else right
		target.multimesh = mm
		target.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func _build_lines() -> void:
	var node: MultiMeshInstance3D = get_node_or_null("Lines") as MultiMeshInstance3D
	if node == null or not paint_edges:
		return

	var plane := PlaneMesh.new()
	plane.size = Vector2(LINE_WIDTH, 3.0)

	var material := StandardMaterial3D.new()
	material.albedo_color = Color(0.88, 0.88, 0.86)
	material.roughness = 0.6
	plane.material = material

	var step_m: float = 3.0
	var n: int = _curve_points.size()
	var seg_len: float = _total_length / float(n)
	var count: int = maxi(int(_total_length / step_m), 8)

	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = plane
	mm.instance_count = count * 2

	var edge_offset: float = road_width * 0.5 - LINE_WIDTH * 1.2
	for k in count:
		var idx: int = int(float(k) * step_m / seg_len) % n
		var pos: Vector3 = _curve_points[idx]
		var dir: Vector3 = _curve_points[(idx + 1) % n] - pos
		if dir.length_squared() < 0.0001:
			dir = Vector3.FORWARD
		var basis: Basis = Basis.looking_at(dir.normalized(), Vector3.UP)
		var side: Vector3 = _side_at(idx)
		# Поднимаем над асфальтом, чтобы не мерцало
		var lift := Vector3.UP * 0.012
		mm.set_instance_transform(
			k * 2, Transform3D(basis, pos - side * edge_offset + lift)
		)
		mm.set_instance_transform(
			k * 2 + 1, Transform3D(basis, pos + side * edge_offset + lift)
		)
	node.multimesh = mm
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func _scatter_scenery() -> void:
	var node: MultiMeshInstance3D = get_node_or_null("Scenery/TreeInstances") as MultiMeshInstance3D
	if node == null:
		return

	var rng := RandomNumberGenerator.new()
	rng.seed = world_seed

	# Базовая ель из glTF: берём меш из импортированной сцены.
	var source_mesh: Mesh = _load_first_mesh("res://assets/nature/Tree_01_Art.glb")
	if source_mesh == null:
		return

	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = source_mesh
	mm.instance_count = tree_count

	var n: int = _curve_points.size()
	for i in tree_count:
		var t: float = rng.randf()
		var idx: int = int(t * n) % n
		var pos: Vector3 = _curve_points[idx]
		var side: Vector3 = _side_at(idx)
		var dist: float = rng.randf_range(scenery_min_distance, scenery_max_distance)
		var sign_side: float = -1.0 if rng.randf() < 0.5 else 1.0
		var ground: Vector3 = pos + side * dist * sign_side
		var scale: float = rng.randf_range(0.7, 1.5)
		var rot: Basis = Basis(Vector3.UP, rng.randf() * TAU)
		rot = rot.scaled(Vector3.ONE * scale)
		mm.set_instance_transform(i, Transform3D(rot, ground))
	node.multimesh = mm

	_scatter_glb_props(rng)


## Расставляет готовые glTF-модели (камни, кусты) как отдельные ноды.
func _scatter_glb_props(rng: RandomNumberGenerator) -> void:
	var parent: Node3D = get_node_or_null("Scenery/GlbProps") as Node3D
	if parent == null:
		return
	for child in parent.get_children():
		child.queue_free()

	var rock_scene: PackedScene = load("res://assets/nature/Rock_01_Art.glb") as PackedScene
	var bush_scene: PackedScene = load("res://assets/nature/Bush_01_Art.glb") as PackedScene
	if rock_scene == null and bush_scene == null:
		return

	var n: int = _curve_points.size()
	for i in rock_count:
		var scene: PackedScene = rock_scene if i % 3 != 0 else bush_scene
		if scene == null:
			scene = bush_scene if rock_scene == null else rock_scene
		if scene == null:
			continue
		var inst: Node3D = scene.instantiate() as Node3D
		if inst == null:
			continue
		var t: float = rng.randf()
		var idx: int = int(t * n) % n
		var pos: Vector3 = _curve_points[idx]
		var side: Vector3 = _side_at(idx)
		var dist: float = rng.randf_range(scenery_min_distance + 3.0, scenery_max_distance)
		var sign_side: float = -1.0 if rng.randf() < 0.5 else 1.0
		inst.position = pos + side * dist * sign_side
		inst.rotation.y = rng.randf() * TAU
		var s: float = rng.randf_range(0.8, 2.2)
		inst.scale = Vector3.ONE * s
		parent.add_child(inst)


## Загружает первый меш из glTF-сцены (для MultiMesh).
func _load_first_mesh(path: String) -> Mesh:
	var scene: PackedScene = load(path) as PackedScene
	if scene == null:
		return null
	var root: Node = scene.instantiate()
	var mesh: Mesh = _find_mesh(root)
	root.free()
	return mesh


func _find_mesh(node: Node) -> Mesh:
	if node is MeshInstance3D:
		var mi: MeshInstance3D = node as MeshInstance3D
		if mi.mesh != null:
			return mi.mesh
	for child in node.get_children():
		var found: Mesh = _find_mesh(child)
		if found != null:
			return found
	return null


func _build_checkpoints() -> void:
	var parent: Node3D = get_node_or_null("Checkpoints") as Node3D
	if parent == null:
		return
	for child in parent.get_children():
		child.queue_free()

	var count: int = 16
	for i in count:
		var t: float = float(i) / float(count)
		var xform: Transform3D = sample_at(t)
		var marker := Marker3D.new()
		marker.name = "Checkpoint%02d" % i
		marker.transform = xform
		parent.add_child(marker)
