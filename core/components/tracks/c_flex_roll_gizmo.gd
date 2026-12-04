class_name C_FlexRollGizmo extends ICapability

###########################
## Кольца крена на flex: начало, конец и ручки (ATTN_27 §27.15, шаги C8.3 и C8.5)
###########################
## Кольцо стоит на точке кривой перпендикулярно ходу. Стрелка на кольце показывает, куда смотрит «верх» лотка (крен в этой точке),
## серая метка это нулевой крен, подпись «крен N°». Колец столько, сколько ключей крена у C_FlexShape: начало (KEY_START),
## каждая ручка изгиба (номер изгиба) и конец (KEY_END). Мышь: ЛКМ по кольцу и тянуть по кольцу, крен шагами 5° (Shift: 1°).
##  - свободный конец: крен конца = крен начала + скручивание; клавиши и Shift+колесо делают то же (C_FlexShape.on_roll_input);
##  - начало без соседа: своё кольцо (start_free_roll); начало с соседом показывается серым кольцом (крен у соседа), тянуть нельзя;
##  - ручка: свой крен в точке вместо «авто» (авто: линейно между ключами); у кольца в «авто» подпись «(авто)»;
##  - конец, привязанный к соседу: серое кольцо, крен у соседа.
## Кольца ручек больше концевых (RING_R_BEND), чтобы не лежать на шаре самой ручки (C_FlexHandle).
## Данные крена хранит C_FlexShape (start_roll, bend_rolls, roll_twist), здесь только вид и ввод. Видно: у растягиваемого flex
## свободные начало и конец (без ввода мышью), у выбранного готового flex все кольца. Ввод мышью идёт теми же событиями, что у
## ручек изгибов (on_pointer_pressed, on_handle_drag, on_handle_released), правка передаётся C_FlexShape событиями
## on_roll_key_begin, on_roll_key_set, on_roll_key_end.

const RING_R := 2.4        # радиус кольца на начале и конце (лоток шириной 3,2 внутри)
const RING_R_BEND := 3.3   # радиус кольца ручки
const TUBE := 0.1          # толщина трубки кольца
const ARROW_LEN := 0.9
const PICK_R := 0.9        # радиус шаров захвата вдоль кольца
const PICK_COUNT := 12
const LIFT := 0.5          # центр кольца над точкой кривой вдоль «верха»

static var _mat_ring: StandardMaterial3D
static var _mat_locked: StandardMaterial3D
static var _mat_arrow: StandardMaterial3D
static var _mat_start: StandardMaterial3D
static var _mat_zero: StandardMaterial3D
static var _mat_hover: StandardMaterial3D   # XX claude-coaster C9.3: кольцо под курсором или в драге


## Одно кольцо: свой ключ крена, ноды, захват
class Ring extends RefCounted:
	var key := 0
	var radius := 2.4
	var root: Node3D
	var ring: MeshInstance3D
	var arrow: MeshInstance3D
	var arrow_start: MeshInstance3D   # тусклая стрелка крена начала, только у кольца конца
	var zero: MeshInstance3D
	var label: Label3D
	var area: Area3D
	var t_local := Vector3(0, 0, -1)   # ход в точке кольца, в осях Entity


var _shape: C_FlexShape
var _rings: Array[Ring] = []
var _drag_ring: Ring
var _hover_ring: Ring


func on_entity_ready() -> void:
	_shape = get_comp(C_FlexShape) as C_FlexShape
	_refresh()


func on_component_added(_t: Script) -> void:
	_refresh()


func on_component_removed(_t: Script) -> void:
	if _drag_ring != null and not has_comp(C_Selected):
		_end_drag()
	_refresh()


func on_curve_changed(_d: Dictionary) -> void:
	_refresh()


func on_bends_changed(_d: Dictionary) -> void:
	_refresh()


func on_flex_final(_d: Dictionary) -> void:
	_refresh()


func on_flex_edit_started(_d: Dictionary) -> void:
	_refresh()


func on_stretch_ended(_d: Dictionary) -> void:
	_refresh()


static func _ensure_materials() -> void:
	if _mat_ring != null:
		return
	_mat_ring = _unshaded(Color(0.2, 0.75, 1.0))
	_mat_locked = _unshaded(Color(0.5, 0.55, 0.62, 0.8))
	_mat_arrow = _unshaded(Color(1.0, 0.85, 0.1))
	_mat_start = _unshaded(Color(0.75, 0.6, 0.15, 0.7))
	_mat_zero = _unshaded(Color(0.65, 0.65, 0.7))
	_mat_hover = _unshaded(Color(1.0, 1.0, 0.75))


static func _unshaded(c: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = c
	m.no_depth_test = true
	m.render_priority = 10
	if c.a < 1.0:
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	return m


## Ключи колец по порядку вдоль flex: начало, изгибы, конец
func _wanted_keys() -> Array[int]:
	var keys: Array[int] = [C_FlexShape.KEY_START]
	for i in _shape.bends.size():
		keys.append(i)
	keys.append(C_FlexShape.KEY_END)
	return keys


func _clear_rings() -> void:
	for r in _rings:
		if r.root != null and is_instance_valid(r.root):
			r.root.queue_free()
	_rings.clear()
	_drag_ring = null
	_hover_ring = null


func _make_ring(key: int) -> Ring:
	_ensure_materials()
	var r := Ring.new()
	r.key = key
	r.radius = RING_R if key < 0 else RING_R_BEND
	r.root = Node3D.new()
	r.root.name = "FlexRollGizmo"
	entity.add_child(r.root)
	r.ring = MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = r.radius - TUBE
	tm.outer_radius = r.radius + TUBE
	r.ring.mesh = tm
	r.ring.material_override = _mat_ring
	r.root.add_child(r.ring)
	r.arrow = _make_arrow(r, _mat_arrow, 1.0)
	if key == C_FlexShape.KEY_END:
		r.arrow_start = _make_arrow(r, _mat_start, 0.6)
	r.zero = MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(0.12, 0.12, 0.5)
	r.zero.mesh = bm
	r.zero.material_override = _mat_zero
	r.zero.position = Vector3(0, 0, r.radius)   # метка нулевого крена: «верх» без крена
	r.root.add_child(r.zero)
	r.label = Label3D.new()
	r.label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	r.label.no_depth_test = true
	r.label.font_size = 48
	r.label.pixel_size = 0.02
	r.label.position = Vector3(0, 0, r.radius + 1.2)
	r.root.add_child(r.label)
	# Захват: шары вдоль кольца (клик по треку рядом с кольцом не должен тянуть его)
	r.area = Area3D.new()
	r.area.name = "FlexRollPick"
	r.area.collision_layer = 0
	r.area.collision_mask = 0
	for i in PICK_COUNT:
		var a := TAU * float(i) / float(PICK_COUNT)
		var cs := CollisionShape3D.new()
		var sp := SphereShape3D.new()
		sp.radius = PICK_R
		cs.shape = sp
		cs.position = Vector3(sin(a) * r.radius, 0.0, cos(a) * r.radius)
		r.area.add_child(cs)
	r.root.add_child(r.area)
	return r


func _make_arrow(r: Ring, mat: StandardMaterial3D, k: float) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 0.0
	cm.bottom_radius = 0.28 * k
	cm.height = ARROW_LEN * k
	mi.mesh = cm
	mi.material_override = mat
	r.root.add_child(mi)
	return mi


## Что показываем: 0 ничего, 1 растягивание (только свободные начало и конец), 2 выбранный готовый flex (все кольца)
func _show_mode() -> int:
	if _shape == null:
		return 0
	if _shape.stretching:
		return 1
	if has_comp(C_Selected) and not has_comp(C_Ghost) and not has_comp(C_Drag):
		return 2
	return 0


func _ring_visible(r: Ring, mode: int) -> bool:
	if mode == 2:
		return true
	return mode == 1 and r.key < 0 and not _shape.roll_key_locked(r.key)


func _ring_interactive(r: Ring, mode: int) -> bool:
	return mode == 2 and _shape.roll_key_editable(r.key) and not has_comp(C_Ghost)


func _refresh() -> void:
	if _shape == null:
		return
	var path := get_comp(C_Path) as C_Path
	var mode := _show_mode()
	var ok := mode != 0 and path != null and path.curve != null and path.curve.get_point_count() >= 2
	if not ok:
		for r in _rings:
			_hide(r)
		return
	var keys := _wanted_keys()
	var same := keys.size() == _rings.size()
	if same:
		for i in keys.size():
			if _rings[i].key != keys[i]:
				same = false
				break
	if not same:
		_clear_rings()
		for k in keys:
			_rings.append(_make_ring(k))
	var cv := path.curve
	var L := cv.get_baked_length()
	for r in _rings:
		if not _ring_visible(r, mode):
			_hide(r)
			continue
		var p: Vector3
		var t: Vector3
		match r.key:
			C_FlexShape.KEY_START:
				p = cv.get_point_position(0)
				t = (cv.sample_baked(minf(0.25, L)) - cv.sample_baked(0.0)).normalized()
			C_FlexShape.KEY_END:
				p = cv.get_point_position(cv.get_point_count() - 1)
				t = (cv.sample_baked(L) - cv.sample_baked(maxf(L - 0.25, 0.0))).normalized()
			_:
				var s := cv.get_closest_offset(_shape.bend_local(r.key))
				p = cv.sample_baked(s)
				t = (cv.sample_baked(minf(s + 0.125, L)) - cv.sample_baked(maxf(s - 0.125, 0.0))).normalized()
		if t.is_zero_approx() or absf(t.dot(Vector3.UP)) > 0.9999:
			_hide(r)   # ход строго вертикален: ориентации «верха» нет
			continue
		var rb := JointMath.ring_basis(t)
		r.t_local = t
		r.root.transform = Transform3D(rb, p + rb.z * LIFT)
		r.root.visible = true
		var locked := _shape.roll_key_locked(r.key)
		r.ring.material_override = _ring_mat(r, locked)
		var layer := Global.active_layers(['handles']) if _ring_interactive(r, mode) else 0
		if r.area.collision_layer != layer:
			r.area.collision_layer = layer
		var roll := _shape.roll_key_deg(r.key)
		_place_arrow(r, r.arrow, roll)
		if r.arrow_start != null:
			_place_arrow(r, r.arrow_start, _shape.start_roll)
		var note := " (сосед)" if locked else (" (авто)" if _shape.roll_key_auto(r.key) else "")
		r.label.text = "%s %+.0f°%s" % [_title(r.key), roll, note]


## Материал кольца: серое закреплённое, яркое под курсором или в драге, иначе обычное
func _ring_mat(r: Ring, locked: bool) -> StandardMaterial3D:
	if locked:
		return _mat_locked
	return _mat_hover if (r == _hover_ring or r == _drag_ring) else _mat_ring


func _apply_looks() -> void:
	for r in _rings:
		r.ring.material_override = _ring_mat(r, _shape.roll_key_locked(r.key))


## XX claude-coaster C9.3: кольцо под курсором ярче (событие шлёт SelectTool)
func on_handle_hover(d: Dictionary) -> void:
	var col = d.get("collider")
	var hit: Ring = null
	if _shape != null and col is Area3D:
		var mode := _show_mode()
		for r in _rings:
			if r.area == col and _ring_interactive(r, mode):
				hit = r
				break
	if hit != _hover_ring:
		_hover_ring = hit
		_apply_looks()


func _hide(r: Ring) -> void:
	r.root.visible = false
	if r.area.collision_layer != 0:
		r.area.collision_layer = 0


func _title(key: int) -> String:
	match key:
		C_FlexShape.KEY_START:
			return "крен начала"
		C_FlexShape.KEY_END:
			return "крен конца"
	return "крен ручки"


## Стрелка на кольце под углом roll (градусы, + «верх» уходит вправо), остриём наружу
func _place_arrow(r: Ring, arrow: MeshInstance3D, roll_deg: float) -> void:
	var a := deg_to_rad(roll_deg)
	var dir := Vector3(sin(a), 0.0, cos(a))   # в осях кольца: X вправо, Z «верх»
	var y_axis := Vector3(0, 1, 0)           # ось тора, она же ход
	arrow.transform = Transform3D(Basis(y_axis, dir, y_axis.cross(dir)), dir * (r.radius + ARROW_LEN * 0.5))


# ==========================================
# Ввод мышью (события шлёт SelectTool, словарь общий с ручками изгибов)
# ==========================================

func on_pointer_pressed(d: Dictionary) -> void:
	if d.get("consumed", false) or _shape == null:
		return
	var mode := _show_mode()
	for r in _rings:
		if d.get("collider") == r.area and _ring_interactive(r, mode):
			_drag_ring = r
			_apply_looks()
			entity.send_event("on_roll_key_begin", {"key": r.key})
			d["consumed"] = true
			d["drag"] = true
			return


func on_handle_drag(d: Dictionary) -> void:
	if _drag_ring == null or _shape == null:
		return
	var t_w := (entity.global_basis * _drag_ring.t_local).normalized()
	var center_w := _drag_ring.root.global_position
	var hit = Plane(t_w, center_w).intersects_ray(d.from, d.dir)
	if hit == null:
		return
	var v: Vector3 = (hit as Vector3) - center_w
	if v.length_squared() < 0.01:
		return   # курсор в центре кольца: угла нет
	# Крен, на который указывает курсор вокруг хода (правая тройка, + правый край ниже). Что с ним делать (скручивание конца,
	# свой крен ручки или начала), решает C_FlexShape.on_roll_key_set
	var step := 1.0 if Input.is_key_pressed(KEY_SHIFT) else C_FlexShape.ROLL_STEP
	entity.send_event("on_roll_key_set", {"key": _drag_ring.key, "roll": JointMath.roll_of_point(t_w, v), "step": step})


func on_handle_released(_d: Dictionary) -> void:
	_end_drag()


func _end_drag() -> void:
	if _drag_ring != null:
		_drag_ring = null
		_apply_looks()
		entity.send_event("on_roll_key_end", {})
