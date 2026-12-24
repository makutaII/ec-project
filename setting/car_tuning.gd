class_name CarTuning extends RefCounted

# XX claude-car CS6 D7 (новый файл)
###########################
## CarTuning. Ручки поведения машины вне провода, F3 вкладка «Машина»
###########################
## Читает CarBody (ATTN_28 §28.12).
## Числа общие для всех машин, живут в Settings [car_tuning] (переживают перезапуск). Правятся в F3 (DebugCarTab); значения по умолчанию подобраны
## по ощущению и задают код, пока автор не подберёт свои. Единицы: ю (1 ю = 1 см модели), секунды. Время падения подчиняется тому же вертикальному
## масштабу, что у вагона (RailPhysics.VERTICAL_SCALE): иначе машина на модели 1:87 падает слишком медленно.

const SECTION := "car_tuning"
## Общие значения по умолчанию для всех машин (в репозитории); «В умолчания» в F3 пишет сюда
const PATH := "res://data/car_tuning.tres"

const GROUPS: Array[Dictionary] = [
	{"id": "fall", "title": "Падение и кувырок"},
	{"id": "wheels", "title": "На опоре"},
]

## key, group, подпись, min, max, step, значение по умолчанию, подсказка
const PARAMS: Array[Array] = [
	[&"fall_gravity", "fall", "Гравитация, ю/с²", 10.0, 5000.0, 10.0, RailPhysics.G_SLIDE, "9.8 × вертикальный масштаб вагона (RailPhysics.VERTICAL_SCALE 80)"],
	[&"flip_deg", "fall", "Порог переворота, °", 10.0, 89.0, 1.0, 45.0, "Крен к опоре больше порога: машина лежит, колёса не тянут"],
	[&"com_k", "fall", "Высота центра масс, доля высоты", 0.05, 0.8, 0.01, 0.35, "Выше: легче опрокинуть. Применяется при сходе с провода"],
	[&"grip_lat", "wheels", "Боковое сцепление колёс, μ", 0.0, 2.0, 0.05, 0.8, "0: скользит боком как по льду"],
	[&"body_friction", "wheels", "Трение корпуса на боку, μ", 0.0, 2.0, 0.05, 0.5, "Лежащая машина"],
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
		set_v(p[0], default_of(p[0]))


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
