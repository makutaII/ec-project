class_name RoadIndicatorFactory extends RefCounted

# XX claude-car F2 (новый файл)
###########################
## Фабрика индикаторов навесов дороги (ATTN_28 §28.7, CS6, шаг F2, P6)
###########################
## `build(style, visual)` собирает индикатор из примитивов Godot (цилиндр опоры, плоскость и коробка таблички и корпуса, сферы ламп) или ставит модель из `visual.scene`.
## `apply_code(built, code)` зажигает лампы по коду состояния навеса (`RoadDevice._compute_lamp_code`: 0 нет питания, 1 красная, 2 зелёная, 3 оранжевая, 4 яркая оранжевая,
## 5 синяя, 6 голубая). Размеры в юнитах (1 ю = 1 см, H0 1:87): опора светофора 4–5 ю, знак на столбе 1–1.5 ю, лампа 0.3–0.4 ю.
## Система координат индикатора: основание в нуле, +Y вверх, лицом (табличка, лампы) смотрит +Z корня; хозяин поворачивает корень лицом к полотну.
## Виды: signal (микросветофор, две лампы красная и зелёная), bus_stop (знак остановки «H» на столбе, лампа-маркер под ним), parking (синий знак «P», лампа под ним),
## sensor (низкая серая тумба со светодиодом), direction (указатель перевода, две стрелки, горит выбранная), charger (площадка зарядки с лампой), marker (метка магнита).

const AUTO := &"auto"
const SIGNAL := &"signal"
const BUS_STOP := &"bus_stop"
const PARKING := &"parking"
const SENSOR := &"sensor"
const DIRECTION := &"direction"
const CHARGER := &"charger"
const MARKER := &"marker"
const STYLES: Array[StringName] = [SIGNAL, BUS_STOP, PARKING, SENSOR, DIRECTION, CHARGER, MARKER]

## Радиус лампы, ю (диаметр 0.34, в пределах 0.3–0.4)
const LAMP_R := 0.17
const POLE_R := 0.1
const COL_POLE := Color(0.55, 0.56, 0.6)
const COL_HOUSING := Color(0.12, 0.12, 0.14)
const COL_BUS := Color(0.05, 0.45, 0.22)
const COL_PARK := Color(0.1, 0.25, 0.8)
const COL_SENSOR := Color(0.5, 0.5, 0.53)
const COL_DIR := Color(0.1, 0.12, 0.3)
const COL_PAD := Color(0.35, 0.36, 0.4)
const COL_DIM := Color(0.2, 0.2, 0.22)


## Готовый индикатор: корень, лампы и материалы ламп, центр области клика
class Built extends RefCounted:
	var root: Node3D
	var style: StringName = &""
	var lamps: Array[MeshInstance3D] = []
	var mats: Array[StandardMaterial3D] = []
	## Центр области клика в кадре корня (до масштаба корня), ю
	var click := Vector3.ZERO
	var code := -1
	var from_scene := false


## Вид по навесу: явный `visual.style`, иначе по виду навеса. Стоп на маршруте кармана (route >= 0) это знак остановки, стоп на любом маршруте это микросветофор
static func style_for(kind: StringName, route: int, visual: RoadIndicatorVisual) -> StringName:
	if visual != null and StringName(visual.style) != AUTO and STYLES.has(StringName(visual.style)):
		return StringName(visual.style)
	match kind:
		RoadDevice.KIND_STOP:
			return BUS_STOP if route >= 0 else SIGNAL
		RoadDevice.KIND_PARKING:
			return PARKING
		RoadDevice.KIND_SENSOR:
			return SENSOR
		RoadDevice.KIND_DRIVE:
			return DIRECTION
		RoadDevice.KIND_CHARGER:
			return CHARGER
		RoadDevice.KIND_MAGNET:
			return MARKER
	return MARKER


## Сколько ламп у вида (у двухламповых первая главная)
static func lamp_count(style: StringName) -> int:
	return 2 if (style == SIGNAL or style == DIRECTION) else 1


static func build(style: StringName, visual: RoadIndicatorVisual = null) -> Built:
	var b := Built.new()
	b.style = style
	b.root = Node3D.new()
	var k := 1.0 if visual == null else maxf(visual.scale, 0.05)
	b.root.scale = Vector3.ONE * k
	if visual != null and visual.scene != null:
		var inst := visual.scene.instantiate()
		if inst is Node3D:
			b.from_scene = true
			b.root.add_child(inst)
			_collect_scene_lamps(b, inst)
			var click := inst.find_child("Click", true, false) as Node3D
			b.click = click.position if click != null else Vector3(0.0, 1.0, 0.0)
			return b
		inst.queue_free()
	var tint := Color(0, 0, 0, 0) if visual == null else visual.tint
	match style:
		SIGNAL:
			_build_signal(b, tint)
		BUS_STOP:
			_build_bus_stop(b, tint)
		PARKING:
			_build_parking(b, tint)
		SENSOR:
			_build_sensor(b, tint)
		DIRECTION:
			_build_direction(b, tint)
		CHARGER:
			_build_charger(b, tint)
		_:
			_build_marker(b, tint)
	return b


## Лампы модели: меши, имя которых начинается с «Lamp»
static func _collect_scene_lamps(b: Built, node: Node) -> void:
	for c in node.get_children():
		if c is MeshInstance3D and String(c.name).begins_with("Lamp"):
			var m := _lamp_mat()
			(c as MeshInstance3D).material_override = m
			b.lamps.append(c as MeshInstance3D)
			b.mats.append(m)
		_collect_scene_lamps(b, c)


# ==========================================
# Виды из примитивов
# ==========================================

static func _plastic(c: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = 0.7
	return m


static func _lamp_mat() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = COL_DIM
	m.emission_enabled = true
	m.emission = COL_DIM
	m.emission_energy_multiplier = 0.0
	m.roughness = 0.4
	return m


static func _put(parent: Node3D, mesh: Mesh, mat: Material, name: String, pos: Vector3, rot := Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = name
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	mi.rotation = rot
	parent.add_child(mi)
	return mi


static func _box(parent: Node3D, name: String, size: Vector3, pos: Vector3, mat: Material, rot := Vector3.ZERO) -> MeshInstance3D:
	var bm := BoxMesh.new()
	bm.size = size
	return _put(parent, bm, mat, name, pos, rot)


static func _cyl(parent: Node3D, name: String, r: float, h: float, pos: Vector3, mat: Material, rot := Vector3.ZERO) -> MeshInstance3D:
	var cm := CylinderMesh.new()
	cm.top_radius = r
	cm.bottom_radius = r
	cm.height = h
	cm.radial_segments = 16
	return _put(parent, cm, mat, name, pos, rot)


static func _lamp(b: Built, pos: Vector3, r := LAMP_R) -> void:
	var sm := SphereMesh.new()
	sm.radius = r
	sm.height = r * 2.0
	sm.radial_segments = 16
	sm.rings = 8
	var m := _lamp_mat()
	b.lamps.append(_put(b.root, sm, m, "Lamp%d" % b.lamps.size(), pos))
	b.mats.append(m)


## Опора от земли до высоты h и круглое основание
static func _pole(b: Built, h: float, color: Color) -> void:
	var m := _plastic(color)
	_cyl(b.root, "Pole", POLE_R, h, Vector3(0.0, h * 0.5, 0.0), m)
	_cyl(b.root, "Base", POLE_R * 2.6, 0.1, Vector3(0.0, 0.05, 0.0), m)


static func _label(parent: Node3D, text: String, pos: Vector3, color: Color, size: float) -> void:
	var l := Label3D.new()
	l.name = "Sign"
	l.text = text
	l.position = pos
	l.modulate = color
	l.pixel_size = 0.01
	l.font_size = int(size * 100.0)
	l.outline_size = 0
	l.shaded = false
	parent.add_child(l)


## Микросветофор: опора 3.7 ю, корпус 0.5 x 1.1 x 0.4, сверху красная лампа, снизу зелёная (всего 4.8 ю)
static func _build_signal(b: Built, tint: Color) -> void:
	var h := 3.7
	_pole(b, h, COL_POLE)
	var hc := COL_HOUSING if tint.a <= 0.0 else tint
	_box(b.root, "Housing", Vector3(0.5, 1.1, 0.4), Vector3(0.0, h + 0.55, 0.0), _plastic(hc))
	_lamp(b, Vector3(0.0, h + 0.8, 0.2))
	_lamp(b, Vector3(0.0, h + 0.3, 0.2))
	b.click = Vector3(0.0, h + 0.55, 0.0)


## Знак остановки: столб 1.0 ю, зелёный круг 0.64 ю с жёлтой «H» (всего 1.5 ю), лампа-маркер на столбе под ним
static func _build_bus_stop(b: Built, tint: Color) -> void:
	var h := 1.0
	_pole(b, h, COL_POLE)
	var c := COL_BUS if tint.a <= 0.0 else tint
	_cyl(b.root, "Plate", 0.32, 0.05, Vector3(0.0, h + 0.15, 0.0), _plastic(c), Vector3(PI * 0.5, 0.0, 0.0))
	_label(b.root, "H", Vector3(0.0, h + 0.15, 0.04), Color(1.0, 0.85, 0.1), 0.4)
	_lamp(b, Vector3(0.0, h - 0.3, 0.14))
	b.click = Vector3(0.0, h + 0.05, 0.0)


## Знак парковки: столб 0.9 ю, синий квадрат 0.6 ю с белой «P» (всего 1.5 ю), лампа на столбе под ним
static func _build_parking(b: Built, tint: Color) -> void:
	var h := 0.9
	_pole(b, h, COL_POLE)
	var c := COL_PARK if tint.a <= 0.0 else tint
	_box(b.root, "Plate", Vector3(0.6, 0.6, 0.05), Vector3(0.0, h + 0.3, 0.0), _plastic(c))
	_label(b.root, "P", Vector3(0.0, h + 0.3, 0.04), Color(1, 1, 1), 0.45)
	_lamp(b, Vector3(0.0, h - 0.28, 0.14))
	b.click = Vector3(0.0, h + 0.05, 0.0)


## Сенсор: низкая серая тумба 0.8 x 0.6 x 0.6 ю со светодиодом сверху (нажать нельзя, клика нет)
static func _build_sensor(b: Built, tint: Color) -> void:
	var c := COL_SENSOR if tint.a <= 0.0 else tint
	_box(b.root, "Cabinet", Vector3(0.8, 0.6, 0.6), Vector3(0.0, 0.3, 0.0), _plastic(c))
	_lamp(b, Vector3(0.0, 0.66, 0.15), 0.12)
	b.click = Vector3(0.0, 0.3, 0.0)


## Указатель перевода: столб 0.9 ю, тёмная табличка 0.9 x 0.45 ю (всего 1.35 ю), две стрелки-лампы (левая для положения «покой», правая для положения «включено»)
static func _build_direction(b: Built, tint: Color) -> void:
	var h := 0.9
	_pole(b, h, COL_POLE)
	var c := COL_DIR if tint.a <= 0.0 else tint
	_box(b.root, "Plate", Vector3(0.9, 0.45, 0.05), Vector3(0.0, h + 0.2, 0.0), _plastic(c))
	for side in [-1.0, 1.0]:
		var pm := PrismMesh.new()
		pm.size = Vector3(0.3, 0.3, 0.06)
		var m := _lamp_mat()
		var arrow := _put(b.root, pm, m, "Lamp%d" % b.lamps.size(), Vector3(0.22 * side, h + 0.2, 0.04), Vector3(0.0, 0.0, PI * 0.5 * -side))
		b.lamps.append(arrow)
		b.mats.append(m)
	b.click = Vector3(0.0, h + 0.2, 0.0)


## Площадка зарядки: низкий диск 1.4 ю с лампой
static func _build_charger(b: Built, tint: Color) -> void:
	var c := COL_PAD if tint.a <= 0.0 else tint
	_cyl(b.root, "Pad", 0.7, 0.15, Vector3(0.0, 0.075, 0.0), _plastic(c))
	_lamp(b, Vector3(0.0, 0.3, 0.0))
	b.click = Vector3(0.0, 0.3, 0.0)


## Метка магнита: плоская шайба 0.7 ю с маленькой лампой
static func _build_marker(b: Built, tint: Color) -> void:
	var c := COL_PAD if tint.a <= 0.0 else tint
	_cyl(b.root, "Disc", 0.35, 0.1, Vector3(0.0, 0.05, 0.0), _plastic(c))
	_lamp(b, Vector3(0.0, 0.2, 0.0), 0.12)
	b.click = Vector3(0.0, 0.2, 0.0)


# ==========================================
# Состояние ламп
# ==========================================

## Цвет и яркость лампы по коду состояния навеса (для одной лампы)
static func code_look(code: int) -> Array:
	match code:
		1:
			return [Color(1.0, 0.15, 0.1), 1.6]
		2:
			return [Color(0.1, 0.9, 0.25), 1.6]
		3:
			return [Color(1.0, 0.55, 0.1), 0.5]
		4:
			return [Color(1.0, 0.55, 0.1), 1.8]
		5:
			return [Color(0.2, 0.4, 1.0), 0.8]
		6:
			return [Color(0.3, 0.9, 1.0), 1.8]
	return [Color(0.3, 0.3, 0.32), 0.0]


## Вид каждой лампы индикатора для кода: массив [цвет, яркость] по числу ламп. Микросветофор: код 1 горит красная, код 2 зелёная, иначе обе погашены.
## Указатель: код 5 горит левая стрелка (покой), код 6 правая (включено). Остальные виды: одна лампа цветом кода
static func looks(style: StringName, code: int, count: int) -> Array:
	var res: Array = []
	var off := [COL_DIM, 0.0]
	if count >= 2 and style == SIGNAL:
		res = [code_look(1) if code == 1 else off, code_look(2) if code == 2 else off]
	elif count >= 2:
		res = [code_look(5) if code == 5 else off, code_look(6) if code == 6 else off]
	else:
		res = [code_look(code)]
	while res.size() < count:
		res.append(res[0] if res.size() > 0 else off)
	return res


static func apply_code(b: Built, code: int) -> void:
	if b == null or code == b.code:
		return
	b.code = code
	var ls := looks(b.style, code, b.mats.size())
	for i in b.mats.size():
		var c: Color = ls[i][0]
		var m := b.mats[i]
		m.albedo_color = c
		m.emission = c
		m.emission_energy_multiplier = float(ls[i][1])
