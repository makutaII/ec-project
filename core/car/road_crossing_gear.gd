class_name RoadCrossingGear extends Node3D

###########################
## Оборудование переезда (ATTN_28): шлагбаумы, светофоры, знаки. Только вид, коллизий нет
###########################
## Узел живёт под Path3D куска, поэтому z = -d. На каждый подъезд свой корень, повёрнутый лицом к машинам: в его системе
## машина едет по -Z, правая сторона +X (в левостороннем -X). Модели из паспорта (glb):
##   шлагбаум: origin на уровне дороги у стойки; узел boom с origin на оси поворота, закрытая стрела смотрит в -X;
##   светофор: лицом в +Z, узлы lamp_l и lamp_r видны, когда лампа горит;
##   знак: лицом в +Z.

enum Barrier { NONE, HALF, FULL }

const POST_GAP := 0.4
const BOOM_SEGMENT := 0.6
const RED := Color(0.75, 0.05, 0.05)
const WHITE := Color(0.9, 0.9, 0.9)
const DARK := Color(0.08, 0.08, 0.09)
const GREY := Color(0.45, 0.46, 0.48)

## Стрелы: {"node": Node3D, "sign": float} (угол = sign * подъём)
var booms: Array[Dictionary] = []
var lamps_l: Array[Node3D] = []
var lamps_r: Array[Node3D] = []

var _batches := {}   # узел -> SurfaceTool: все его коробки одним мешем (один вызов отрисовки вместо десятков)
var _lit_mesh: BoxMesh
var _lit_material: StandardMaterial3D
var _paint: StandardMaterial3D


## d: расстояния шлагбаумов двух подъездов; road_y: высота дороги там; hw: полуширина полотна
func build(cfg: RoadCrossingConfig, d: Array[float], road_y: Array[float], hw: float, two_lanes: bool,
		barrier: int, lights: bool, signs: bool, left_hand: bool) -> void:
	var s := -1.0 if left_hand else 1.0
	for i in 2:
		var root := Node3D.new()
		root.name = "Approach%d" % (i + 1)
		root.position = Vector3(0.0, 0.0, -d[i])
		root.rotation.y = 0.0 if i == 0 else PI
		add_child(root)
		if barrier == Barrier.HALF:
			# Однополосная дорога: стрела на всю ширину; двухполосная: только своя полоса
			_barrier(cfg, root, s * (hw + POST_GAP), road_y[i], (hw if two_lanes else hw * 2.0) + POST_GAP)
		elif barrier == Barrier.FULL:
			_barrier(cfg, root, s * (hw + POST_GAP), road_y[i], hw + POST_GAP)
			_barrier(cfg, root, -s * (hw + POST_GAP), road_y[i], hw + POST_GAP)
		var post := Vector3(s * (hw + POST_GAP + 0.15), road_y[i], 0.7)
		if lights:
			_light(cfg, root, post)
		if signs:
			_sign(cfg, root, post, lights)
	_commit_batches()
	animate(0.0, false, 0.0)


## progress: 0 стрела поднята, 1 опущена
func animate(progress: float, blinking: bool, phase: float) -> void:
	var lift := (1.0 - clampf(progress, 0.0, 1.0)) * PI * 0.5
	for b in booms:
		(b.node as Node3D).rotation.z = float(b.sign) * lift
	var left := blinking and fmod(phase, 1.0) < 0.5
	for lamp in lamps_l:
		lamp.visible = left
	for lamp in lamps_r:
		lamp.visible = blinking and not left


func _barrier(cfg: RoadCrossingConfig, root: Node3D, x: float, road_y: float, length: float) -> void:
	var side := signf(x)
	if cfg.barrier_scene != null:
		var model := cfg.barrier_scene.instantiate() as Node3D
		if model != null:
			model.position = Vector3(x, road_y, 0.0)
			model.rotation.y = 0.0 if side > 0.0 else PI
			root.add_child(model)
			var found := model.find_child("boom", true, false) as Node3D
			if found != null:
				booms.append({"node": found, "sign": -1.0})
			return
	var pivot_y := road_y + cfg.barrier_height
	_box(root, Vector3(0.3, pivot_y + 0.15, 0.3), Vector3(x, (pivot_y + 0.15) * 0.5, 0.0), GREY)
	var boom := Node3D.new()
	boom.name = "Boom"
	boom.position = Vector3(x, pivot_y, 0.2)
	root.add_child(boom)
	var n := maxi(ceili(length / BOOM_SEGMENT), 1)
	for i in n:
		var seg := length / n
		_box(boom, Vector3(seg, 0.14, 0.1), Vector3(-side * seg * (i + 0.5), 0.0, 0.0), RED if i % 2 == 0 else WHITE)
	_box(boom, Vector3(0.45, 0.26, 0.16), Vector3(side * 0.2, 0.0, 0.0), DARK)   # противовес
	booms.append({"node": boom, "sign": -side})


func _light(cfg: RoadCrossingConfig, root: Node3D, at: Vector3) -> void:
	if cfg.light_scene != null:
		var model := cfg.light_scene.instantiate() as Node3D
		if model != null:
			model.position = at
			root.add_child(model)
			for spec: Array in [["lamp_l", lamps_l], ["lamp_r", lamps_r]]:
				var lamp := model.find_child(spec[0], true, false) as Node3D
				if lamp != null:
					(spec[1] as Array).append(lamp)
			return
	var h := 1.9
	_box(root, Vector3(0.14, at.y + h, 0.14), Vector3(at.x, (at.y + h) * 0.5, at.z), GREY)
	_box(root, Vector3(0.95, 0.42, 0.12), Vector3(at.x, at.y + h, at.z + 0.06), DARK)
	for spec: Array in [[-0.24, lamps_l], [0.24, lamps_r]]:
		var pos := Vector3(at.x + float(spec[0]), at.y + h, at.z + 0.14)
		_box(root, Vector3(0.28, 0.28, 0.04), pos, Color(0.25, 0.04, 0.04))
		(spec[1] as Array).append(_lamp(root, pos + Vector3(0.0, 0.0, 0.015)))


## Андреевский крест: над светофором или на своей стойке
func _sign(cfg: RoadCrossingConfig, root: Node3D, at: Vector3, above_light: bool) -> void:
	if cfg.sign_scene != null:
		var model := cfg.sign_scene.instantiate() as Node3D
		if model != null:
			model.position = at
			root.add_child(model)
			return
	var h := 2.7
	_box(root, Vector3(0.12, at.y + h, 0.12), Vector3(at.x, (at.y + h) * 0.5, at.z - (0.05 if above_light else 0.0)), GREY)
	for angle: float in [PI * 0.22, -PI * 0.22]:
		var centre := Vector3(at.x, at.y + h, at.z + 0.08 + angle * 0.02)
		var turn := Basis(Vector3.BACK, angle)
		_box(root, Vector3(1.0, 0.18, 0.04), centre, WHITE, turn)
		for end: float in [-0.59, 0.59]:
			_box(root, Vector3(0.18, 0.18, 0.04), centre + turn * Vector3(end, 0.0, 0.0), RED, turn)


## Добавляет коробку в общий меш узла parent (цвет в вершинах)
func _box(parent: Node3D, size: Vector3, pos: Vector3, color: Color, turn := Basis.IDENTITY) -> void:
	if not _batches.has(parent):
		var fresh := SurfaceTool.new()
		fresh.begin(Mesh.PRIMITIVE_TRIANGLES)
		_batches[parent] = fresh
	var tool_st: SurfaceTool = _batches[parent]
	var box := BoxMesh.new()
	box.size = size
	var arrays := box.get_mesh_arrays()
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	for i in indices:
		tool_st.set_color(color)
		tool_st.set_normal(turn * normals[i])
		tool_st.add_vertex(turn * vertices[i] + pos)


func _commit_batches() -> void:
	if _paint == null:
		_paint = StandardMaterial3D.new()
		_paint.vertex_color_use_as_albedo = true
		_paint.vertex_color_is_srgb = true
	for parent: Node3D in _batches:
		var mi := MeshInstance3D.new()
		mi.mesh = (_batches[parent] as SurfaceTool).commit()
		mi.material_override = _paint
		parent.add_child(mi)
	_batches.clear()


## Горящая лампа: отдельный меш (её включают и выключают), общий на все лампы, без тени
func _lamp(parent: Node3D, pos: Vector3) -> MeshInstance3D:
	if _lit_mesh == null:
		_lit_mesh = BoxMesh.new()
		_lit_mesh.size = Vector3(0.3, 0.3, 0.06)
		_lit_material = StandardMaterial3D.new()
		_lit_material.albedo_color = Color(1.0, 0.15, 0.1)
		_lit_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	var mi := MeshInstance3D.new()
	mi.mesh = _lit_mesh
	mi.material_override = _lit_material
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.position = pos
	parent.add_child(mi)
	return mi
