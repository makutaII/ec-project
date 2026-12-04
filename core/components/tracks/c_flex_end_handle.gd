class_name C_FlexEndHandle extends ICapability

###########################
## Способность. Ручка свободного конца flex горок (ATTN_27 §27.15, шаг C9.1)
###########################
## Шар стоит чуть впереди конца вдоль его хода: кольцо крена конца (C_FlexRollGizmo) лежит на самом конце, и шар не должен
## накрывать его захват. ЛКМ по шару и тянуть: конец (C_FlexShape.target) идёт за курсором свободно в плоскости начала, то есть
## меняются и длина, и направление конца. Рядом со свободным сокетом соседа конец привязывается (C9.2); привязанный конец тоже
## можно тянуть: он отцепляется, когда курсор уходит из радиуса снапа. Пока тянем, R/F (±1), Shift+R/F и PgUp/PgDn (±5) меняют
## высоту свободного конца. Видна только у выбранного готового flex. У начала ручки нет. Данные хранит C_FlexShape, здесь только ввод и нод.
## Ввод идёт теми же событиями, что у ручек изгибов (on_pointer_pressed, on_handle_drag, on_handle_released); правка
## уходит в C_FlexShape событиями on_bend_edit_begin, on_end_moved, on_end_level, on_bend_edit_end (откат невалидного результата там же).
## Ставится в список компонентов flex горок (FlexEndHandleSetting); у рельсового flex её нет.

const RADIUS := 1.2
const PICK_RADIUS := 1.8
const LIFT := 1.2         # шар над кривой
const AHEAD := 3.6        # шар впереди конца вдоль хода: дальше захвата колец крена (2,4 + 0,9)

static var _mat: StandardMaterial3D
static var _mat_hover: StandardMaterial3D   # XX claude-coaster C9.3: шар под курсором или в драге

var _shape: C_FlexShape
var _area: Area3D
var _dragging := false
var _hover := false
var _drag_y := 0.0
var _grab := Vector2.ZERO   # смещение курсора от конца в плоскости начала в момент нажатия


func _init() -> void:
	set_process_unhandled_input(false)   # клавиши нужны только пока тянем ручку


func on_entity_ready() -> void:
	_shape = get_comp(C_FlexShape) as C_FlexShape
	_sync()


func on_component_added(_t: Script) -> void:
	_sync()


func on_component_removed(_t: Script) -> void:
	if _dragging and not has_comp(C_Selected):
		_end_drag()
	_sync()


func on_bends_changed(_d: Dictionary) -> void:
	_sync()


func on_curve_changed(_d: Dictionary) -> void:
	_sync()


func _is_active() -> bool:
	return _shape != null and has_comp(C_Selected) and not has_comp(C_Ghost) and not has_comp(C_Drag) and not _shape.stretching


## Единичный ход в конце кривой в горизонтали, в осях Entity. Нулевой ход (кривая короче метра): вперёд, -Z
static func ahead_dir(curve: Curve3D) -> Vector3:
	if curve == null or curve.get_point_count() < 2:
		return Vector3(0.0, 0.0, -1.0)
	var total := curve.get_baked_length()
	var d := curve.sample_baked(total) - curve.sample_baked(maxf(total - 1.0, 0.0))
	d.y = 0.0
	if d.length_squared() < 1e-6:
		return Vector3(0.0, 0.0, -1.0)
	return d.normalized()


## Цель конца в плоскости начала (x вправо, y вперёд) по точке курсора в осях Entity и смещению захвата
static func target_for(pointer_local: Vector3, grab: Vector2) -> Vector2:
	return Vector2(pointer_local.x, -pointer_local.z) - grab


func _sync() -> void:
	if _shape == null:
		return
	var show := _is_active()
	if not show:
		_hover = false
	if _area == null:
		if not show:
			return
		_area = _make_handle()
	_area.visible = show
	var layer := Global.active_layers(['handles']) if show else 0
	if _area.collision_layer != layer:   # слой меняем только при отличии (TDD, пересборка физики)
		_area.collision_layer = layer
	if show:
		var path := get_comp(C_Path) as C_Path
		var ahead := ahead_dir(path.curve if path else null)
		_area.position = _shape.end_local + ahead * AHEAD + Vector3(0.0, LIFT, 0.0)
		if _dragging:
			_drag_y = _area.global_position.y   # шар поднялся (R/F) или конец сел на сокет: плоскость драга за ним
	_apply_look()


## Шар под курсором или в драге ярче и крупнее
func on_handle_hover(d: Dictionary) -> void:
	var on := _area != null and _is_active() and d.get("collider") == _area
	if on != _hover:
		_hover = on
		_apply_look()


func _apply_look() -> void:
	if _area == null:
		return
	var mi := _area.get_child(1) as MeshInstance3D
	if mi == null:
		return
	var on := _hover or _dragging
	mi.material_override = _mat_hover if on else _mat
	mi.scale = Vector3.ONE * (1.25 if on else 1.0)


func _make_handle() -> Area3D:
	if not _mat:
		_mat = StandardMaterial3D.new()
		_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_mat.albedo_color = Color(0.2, 0.8, 1.0)   # голубая, отличается от оранжевых ручек изгибов
		_mat.no_depth_test = true
		_mat.render_priority = 10
		_mat_hover = StandardMaterial3D.new()
		_mat_hover.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_mat_hover.albedo_color = Color(0.85, 1.0, 1.0)
		_mat_hover.no_depth_test = true
		_mat_hover.render_priority = 10
	var a := Area3D.new()
	a.name = "FlexEndHandle"
	a.collision_layer = 0
	a.collision_mask = 0
	var cs := CollisionShape3D.new()
	var sp := SphereShape3D.new()
	sp.radius = PICK_RADIUS
	cs.shape = sp
	a.add_child(cs)
	var mi := MeshInstance3D.new()
	var m := SphereMesh.new()
	m.radius = RADIUS
	m.height = RADIUS * 2.0
	mi.mesh = m
	mi.material_override = _mat
	a.add_child(mi)
	entity.add_child(a)
	return a


# ==========================================
# Ввод (шлёт SelectTool, словарь d общий: consumed и drag пишем в него)
# ==========================================

func on_pointer_pressed(d: Dictionary) -> void:
	if d.get("consumed", false) or _area == null or not _is_active():
		return
	if d.get("collider") != _area:
		return
	var hit: Vector3 = d.get("position", _area.global_position)
	var l: Vector3 = entity.to_local(hit)
	var end_xz := Vector2(_shape.end_local.x, -_shape.end_local.z)
	_grab = Vector2(l.x, -l.z) - end_xz
	_drag_y = _area.global_position.y
	_dragging = true
	_apply_look()
	set_process_unhandled_input(true)
	entity.send_event("on_bend_edit_begin", {})
	d["consumed"] = true
	d["drag"] = true


func on_handle_drag(d: Dictionary) -> void:
	if not _dragging:
		return
	var from: Vector3 = d.from
	var dir: Vector3 = d.dir
	if absf(dir.y) < 0.001:
		return
	var t := (_drag_y - from.y) / dir.y
	if t < 0.0:
		return
	var l: Vector3 = entity.to_local(from + dir * t)
	var pos := target_for(l, _grab)
	entity.send_event("on_end_moved", {"pos": pos, "world": entity.to_global(Vector3(pos.x, 0.0, -pos.y))})


func on_handle_released(_d: Dictionary) -> void:
	_end_drag()


## Высота свободного конца, пока тянем ручку: те же клавиши, что у растягиваемого flex (BuildTool)
func _unhandled_input(event: InputEvent) -> void:
	if not _dragging:
		return
	var n := 0
	var shift := Actions.shift()
	if Actions.pressed_shift_ok(event, &"level_up") and not shift:
		n = 1
	elif Actions.pressed_shift_ok(event, &"level_down") and not shift:
		n = -1
	else:
		n = ElevationInput.levels_from_event(event)
	if n != 0:
		entity.send_event("on_end_level", {"levels": n})
		get_viewport().set_input_as_handled()


func _end_drag() -> void:
	if _dragging:
		_dragging = false
		_apply_look()
		set_process_unhandled_input(false)
		entity.send_event("on_bend_edit_end", {})
