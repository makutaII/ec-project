class_name CarTuning extends RefCounted

# XX claude-car CS6 D7 (новый файл)
###########################
## CarTuning. Ручки поведения машины вне провода и при столкновениях (D7), F3 вкладка «Машина»
###########################
## Числа общие для всех машин, живут в Settings [car_tuning] (переживают перезапуск). Правятся в F3 (DebugCarTab); значения по умолчанию подобраны
## по ощущению и задают код, пока автор не подберёт свои. Единицы: ю (1 ю = 1 см модели), секунды. Время падения подчиняется тому же вертикальному
## масштабу, что у вагона (RailPhysics.VERTICAL_SCALE): иначе машина на модели 1:87 падает слишком медленно.

const SECTION := "car_tuning"
## Общие значения по умолчанию для всех машин (в репозитории); «В умолчания» в F3 пишет сюда
const PATH := "res://data/car_tuning.tres"

const GROUPS: Array[Dictionary] = [
	{"id": "fall", "title": "Падение и кувырок"},
	{"id": "probe", "title": "Препятствия и толкание"},
]

## key, group, подпись, min, max, step, значение по умолчанию, подсказка
const PARAMS: Array[Array] = [
	[&"fall_gravity", "fall", "Гравитация, ю/с²", 10.0, 5000.0, 10.0, RailPhysics.G_SLIDE, "9.8 × вертикальный масштаб вагона (RailPhysics.VERTICAL_SCALE 80)"],
	[&"tumble_delay", "fall", "Пауза до кувырка, с", 0.0, 0.5, 0.005, 0.03, "Сколько в воздухе, прежде чем кузов начнёт вращаться"],
	[&"tumble_accel", "fall", "Ускорение вращения, рад/с²", 0.0, 1000.0, 1.0, 80.0, "Нос вниз вокруг оси X кузова"],
	[&"tumble_max_w", "fall", "Предел вращения, рад/с", 0.0, 200.0, 1.0, 40.0, ""],
	[&"flip_deg", "fall", "Порог переворота, °", 30.0, 180.0, 1.0, 90.0, "Накопленный угол кувырка больше порога: машина остаётся вверх колёсами"],
	[&"free_snap", "fall", "Прилипание к опоре, ю", 0.0, 1.0, 0.01, 0.12, "Ближе этого над поверхностью машина идёт по ней, выше летит"],
	[&"probe_lift", "probe", "Низ пробы над опорой, ю", 0.0, 3.0, 0.05, 0.6, "Ниже этого предмет это поверхность (дорога, стык), а не препятствие"],
	[&"probe_lookahead", "probe", "Запас пробы, ю", 0.0, 2.0, 0.01, 0.15, "Дальше шага, на сколько смотрим вперёд"],
	[&"push_mass", "probe", "Масса толкания предмета", 0.0, 50.0, 0.1, 1.0, "Импульс предмету не больше массы этого размера"],
	[&"object_friction", "probe", "μ предмета без материала", 0.0, 5.0, 0.05, 0.5, "Трение толкаемого RigidBody без своего физического материала"],
	[&"slide_friction", "probe", "Скольжение после удара, ю/с²", 0.0, 500.0, 1.0, 20.0, "Как быстро гасится ход машины, сбитой поездом (без привода колёс)"],
	[&"car_friction", "probe", "μ толкаемой машины", 0.0, 5.0, 0.05, 0.6, "Сопротивление толкаемой машины (колёса стоят, юзом)"],
	[&"push_resist", "probe", "Влияние трения на скорость", 0.0, 20.0, 0.1, 2.0, "Скорость толкающей не выше максимума / (1 + μ × это)"],
]

static var _vals: Dictionary = {}
static var _data: CarTuningData
static var _data_loaded := false


static func _load() -> void:
	_vals = {}
	for p in PARAMS:
		_vals[p[0]] = float(Settings.get_value(SECTION, String(p[0]), default_of(p[0])))


## Файл умолчаний: сменить (тесты) и перечитать; значения из настроек пользователя пересчитываются заново
static func use_defaults_file(path: String) -> void:
	_data = ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE) as CarTuningData if ResourceLoader.exists(path) else null
	_data_loaded = true
	_vals = {}


static func v(key: StringName) -> float:
	if _vals.is_empty():
		_load()
	return float(_vals.get(key, 0.0))


## Число в коде (то, что было бы без файла умолчаний)
static func code_default(key: StringName) -> float:
	for p in PARAMS:
		if p[0] == key:
			return float(p[6])
	return 0.0


## Значение по умолчанию: из data/car_tuning.tres, если ключ там записан, иначе из кода
static func default_of(key: StringName) -> float:
	if not _data_loaded:
		use_defaults_file(PATH)
	if _data != null and _data.values.has(String(key)):
		return float(_data.values[String(key)])
	return code_default(key)


static func set_v(key: StringName, value: float) -> void:
	if _vals.is_empty():
		_load()
	_vals[key] = value
	Settings.set_value(SECTION, String(key), value)


static func reset(key: StringName) -> void:
	set_v(key, default_of(key))


static func reset_all() -> void:
	for p in PARAMS:
		set_v(p[0], float(p[6]))


## Отличия текущих значений от умолчаний: [{key, label, old, value}]
static func diff() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for p in PARAMS:
		var cur := v(p[0])
		var def := default_of(p[0])
		if not is_equal_approx(cur, def):
			out.append({"key": p[0], "label": String(p[2]), "old": def, "value": cur})
	return out


static func diff_text() -> String:
	var lines: PackedStringArray = []
	for d in diff():
		lines.append("%s = %s" % [String(d.key), String.num(d.value, 4)])
	return "\n".join(lines)


## «В умолчания»: записать все текущие значения в файл умолчаний (общие для всех машин, попадают в репозиторий). {ok, message}
static func save_defaults(path: String = PATH) -> Dictionary:
	var res := CarTuningData.new()
	for p in PARAMS:
		res.values[String(p[0])] = v(p[0])
	var err := ResourceSaver.save(res, path)
	if err != OK:
		return {"ok": false, "message": "Не удалось записать %s (код %d). В собранной игре res:// только для чтения." % [path, err]}
	use_defaults_file(path)
	return {"ok": true, "message": "Записано в %s: %d параметров." % [path, PARAMS.size()]}
