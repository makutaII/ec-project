class_name C_StreetLamp extends C_Visual

# XX claude-wire W9a (новый файл)
#####################
## Фонарь (ATTN_23 §23.11, W9a)
#####################
## Уличный фонарь на шине аксессуаров: столб, плечо, головка и свет. Питание по правилам шины: PGM.bus_powered_for(entity) (клемма шины C_BusTerminal
## в паспорте; с правилом физической проводки нужен провод до шины) и напряжение на входе (потери на резисторе роняют яркость, ratio входа).
## Нагрузка на шине: watts при полном свете (AccessoryBus.consumers, bus_watts). Свет плавно разгорается и гаснет.
## Стоит на столе как декор (Build), провод к нему тянут в режиме «Монтаж» или автопроводкой пульта шины.

## Параметры из паспорта (StreetLampSetting)
var height := 5.5
var watts := 0.5
var light_energy := 1.2
var light_range := 14.0
var color := Color(1.0, 0.9, 0.7)

const BASE_R := 0.6
const POLE_R := 0.12
## Скорость разгорания и затухания, доля яркости в секунду
const FADE_SPEED := 3.0

var _body: StaticBody3D
var _light: OmniLight3D
var _head_mat: StandardMaterial3D
## Текущая яркость 0..1
var level := 0.0


func on_added() -> void:
	name = "C_StreetLamp"
	_build()
	_collect_meshes()
	PGM.bus.add_consumer(self)


func _exit_tree() -> void:
	PGM.bus.remove_consumer(self)


## Мощность на шине, Вт (AccessoryBus.step)
func bus_watts() -> float:
	return watts * level


func _build() -> void:
	instance = Node3D.new()
	instance.name = "StreetLamp"
	entity.add_child(instance)
	_body = StaticBody3D.new()
	_body.name = "Body"
	_body.collision_layer = Global.active_layers(["power"])
	_body.collision_mask = 0
	instance.add_child(_body)
	var cs := CollisionShape3D.new()
	var cyl := CylinderShape3D.new()
	cyl.radius = BASE_R
	cyl.height = height + 0.6
	cs.shape = cyl
	cs.position = Vector3(0.0, (height + 0.6) * 0.5, 0.0)
	_body.add_child(cs)
	var dark := Color(0.16, 0.17, 0.19)
	_cyl(Vector3(0, 0.15, 0), BASE_R, 0.3, dark)
	_cyl(Vector3(0, height * 0.5 + 0.15, 0), POLE_R, height, dark)
	_box(Vector3(0.45, height + 0.1, 0), Vector3(0.9, 0.16, 0.16), dark)
	var head := _box(Vector3(0.95, height - 0.05, 0), Vector3(0.9, 0.22, 0.5), Color(0.25, 0.26, 0.3))
	var lens := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(0.7, 0.08, 0.38)
	lens.mesh = bm
	lens.position = Vector3(0, -0.13, 0)
	_head_mat = StandardMaterial3D.new()
	_head_mat.albedo_color = Color(0.9, 0.88, 0.8)
	_head_mat.emission_enabled = true
	_head_mat.emission = color
	_head_mat.emission_energy_multiplier = 0.0
	lens.material_override = _head_mat
	head.add_child(lens)
	_light = OmniLight3D.new()
	_light.position = Vector3(0.95, height - 0.4, 0)
	_light.light_color = color
	_light.omni_range = light_range
	_light.light_energy = 0.0
	_light.visible = false
	instance.add_child(_light)


func _cyl(pos: Vector3, r: float, h: float, col: Color) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var m := CylinderMesh.new()
	m.top_radius = r
	m.bottom_radius = r
	m.height = h
	mi.mesh = m
	mi.position = pos
	var mat := StandardMaterial3D.new()
	mat.albedo_color = col
	mi.material_override = mat
	instance.add_child(mi)
	return mi


func _box(pos: Vector3, size: Vector3, col: Color) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var m := BoxMesh.new()
	m.size = size
	mi.mesh = m
	mi.position = pos
	var mat := StandardMaterial3D.new()
	mat.albedo_color = col
	mi.material_override = mat
	instance.add_child(mi)
	return mi


## Яркость, к которой идёт фонарь: шина запитана для объекта, напряжение на входе (доля номинала не больше 1). Призрак и фонарь вне шины не горят
func target_level() -> float:
	if entity == null or entity.has_comp(C_Ghost) or not PGM.bus_powered_for(entity):
		return 0.0
	var inp := PGM.input_for(entity, C_BusTerminal)
	return 1.0 if inp == null else clampf(inp.ratio(), 0.0, 1.0)


func _physics_process(delta: float) -> void:
	var t := target_level()
	if is_equal_approx(level, t):
		return
	level = move_toward(level, t, FADE_SPEED * delta)
	_apply()


func _apply() -> void:
	if _light == null:
		return
	_light.light_energy = light_energy * level
	_light.visible = level > 0.01
	_head_mat.emission_energy_multiplier = 2.0 * level


## Выбранный и призрак лежат на ghost, остальные на power
func on_select_layer(data: Dictionary) -> void:
	if _body == null:
		return
	_body.collision_layer = Global.active_layers(["ghost"]) if data.get("enabled", false) else Global.active_layers(["power"])
