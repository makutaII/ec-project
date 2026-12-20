extends Node
# class_name не задаём: это синглтон Difficulty (autoload), как CSM и PGM
###########################
## Реестр уровней сложности (ATTN_30 §30.3, шаг L0)
###########################
## Своих правил и своего сейва у реестра нет: правила хранят менеджеры систем (PGM.rules, CSM.rules) и пишут их в сейв партии.
## Уровень это вычисляемое значение: все системы совпали с одним пресетом, значит это он, иначе «custom» («Пользовательский»).
## Поэтому после загрузки партии уровень восстанавливается сам.
##
## Новая система добавляется одним вызовом register(). Словарь системы:
##   id: StringName, title: String (заголовок группы на странице «Игра»)
##   rules: Callable() -> Resource        текущие правила
##   make: Callable(level) -> Resource    правила пресета
##   identify: Callable(rules) -> StringName   пресет по опциям или custom
##   apply: Callable(level)               применить пресет
##   set_option: Callable(key, value)     поправить одну опцию
##   changed: Signal                      правила сменились
##   options: Array[Dictionary]           строки страницы «Игра»: key, title, для списков ids и titles, soon (опция только хранится)

signal level_changed(level: StringName)

const SIMPLE := &"simple"
const STANDARD := &"standard"
const REALISTIC := &"realistic"
const CUSTOM := &"custom"

const ORDER: Array[StringName] = [&"simple", &"standard", &"realistic"]
const TITLES := {&"simple": "Простой", &"standard": "Стандарт", &"realistic": "Реалистичный", &"custom": "Пользовательский"}

var _systems: Array[Dictionary] = []
var _applying := false


func _ready() -> void:
	register(_power_system())
	register(_road_system())


func register(system: Dictionary) -> void:
	if find(system.id).is_empty():
		_systems.append(system)
		var changed: Signal = system.changed
		changed.connect(_on_rules_changed)


func systems() -> Array[Dictionary]:
	return _systems


func find(id: StringName) -> Dictionary:
	for s in _systems:
		if s.id == id:
			return s
	return {}


## Уровень по опциям всех систем
func level() -> StringName:
	var res := &""
	for s in _systems:
		var id: StringName = s.identify.call(s.rules.call())
		if id == CUSTOM or (res != &"" and res != id):
			return CUSTOM
		res = id
	return res if res != &"" else STANDARD


func is_custom() -> bool:
	return level() == CUSTOM


## Применить пресет ко всем системам. «custom» и незнакомые id не применяются
func apply_level(id: StringName) -> void:
	if not ORDER.has(id):
		return
	_applying = true
	for s in _systems:
		s.apply.call(id)
	_applying = false
	level_changed.emit(level())


func set_option(system_id: StringName, key: StringName, value: Variant) -> void:
	var s := find(system_id)
	if not s.is_empty():
		s.set_option.call(key, value)


func value(system_id: StringName, key: StringName) -> Variant:
	var s := find(system_id)
	return null if s.is_empty() else (s.rules.call() as Resource).get(key)


## Значение опции в «Стандарте» (кнопка «Сброс» строки)
func default_value(system_id: StringName, key: StringName) -> Variant:
	var s := find(system_id)
	return null if s.is_empty() else (s.make.call(STANDARD) as Resource).get(key)


func _on_rules_changed() -> void:
	if not _applying:
		level_changed.emit(level())


# ---------------- системы ----------------

func _power_system() -> Dictionary:
	return {
		"id": &"power", "title": "Электрика и шина аксессуаров",
		"rules": func() -> Resource: return PGM.rules,
		"make": func(id: StringName) -> Resource: return DCSPresets.make(id),
		"identify": func(r: DCSRules) -> StringName: return DCSPresets.identify(r),
		"apply": func(id: StringName) -> void: PGM.apply_preset(id),
		"set_option": func(key: StringName, v: Variant) -> void: PGM.set_option(key, v),
		"changed": PGM.rules_changed,
		"options": [
			{"key": &"fidelity", "title": "Токи и лимиты", "ids": [0, 1, 2], "titles": ["Не считаются", "Считаются", "Строгий режим"]},
			{"key": &"wiring_enabled", "title": "Проводка"},
			{"key": &"wiring_required", "title": "Проводка обязательна"},
			{"key": &"supply_required", "title": "Нужна питающая сеть"},
			{"key": &"conflict_policy", "title": "Конфликт выводов", "ids": [0, 1], "titles": ["Ведёт первый", "Отключает оба"]},
			{"key": &"short_protection", "title": "Защита от КЗ", "ids": [0, 1, 2], "titles": ["Нет", "Автосброс", "Ручной сброс"]},
			{"key": &"gaps_enabled", "title": "Изостыки"},
			{"key": &"load_for_lights", "title": "Свет нагружает вывод"},
			{"key": &"connect_policy", "title": "Соединение клемм", "ids": [0, 1], "titles": ["Только одной сети", "Любых сетей"]},
			{"key": &"mix_policy", "title": "Смешение сетей", "ids": [0, 1], "titles": ["Защита", "Предсказуемое поведение"]},
			{"key": &"overheat", "title": "Перегрев", "soon": true},
			{"key": &"common_rail", "title": "Общий рельс", "soon": true},
			{"key": &"dcc_enabled", "title": "DCC", "soon": true},
		],
	}


func _road_system() -> Dictionary:
	return {
		"id": &"road", "title": "Автодороги",
		"rules": func() -> Resource: return CSM.rules,
		"make": func(id: StringName) -> Resource: return CarPresets.make(id),
		"identify": func(r: CarRules) -> StringName: return CarPresets.identify(r),
		"apply": func(id: StringName) -> void: CSM.apply_preset(id),
		"set_option": func(key: StringName, v: Variant) -> void: CSM.set_option(key, v),
		"changed": CSM.rules_changed,
		"options": [
			{"key": &"virtual_controller", "title": "Виртуальный контроллер"},
			{"key": &"distance_assist", "title": "Дистанция без устройства"},
			{"key": &"merge_assist", "title": "Слияние без устройств"},
			{"key": &"crashes", "title": "Аварии машин"},
			{"key": &"crash_push", "title": "Толкание после аварии"},
			{"key": &"sensors_required", "title": "Датчики и катушки нужны"},
			{"key": &"end_of_road", "title": "Конец дороги", "ids": [0, 1, 2], "titles": ["Разворот или стоп", "Стоп", "Уход по инерции"]},
			{"key": &"devices_required", "title": "Устройства на машине", "soon": true},
			{"key": &"battery", "title": "Аккумулятор машины"},
			{"key": &"emergency_timeout", "title": "Снятие застрявшей", "ids": [0.0, 10.0, 30.0, 60.0], "titles": ["Выключено", "10 с", "30 с", "60 с"]},
		],
	}
