class_name CarPresets extends RefCounted

# XX claude-car A1 (новый файл)
#####################
## Пресеты правил автодорог (ATTN_28 §28.7, CS6, A1) по образцу `DCSPresets`
#####################
## «Простой»: всё само, нет аварий, машина у конца дороги разворачивается или встаёт, датчики и устройства на машине не нужны.
## «Стандарт»: аналоговая и цифровая системы доступны игроку, игра помогает (дистанция и слияние без устройств), аварии есть, конец дороги останавливает.
## «Реалистичный»: помощи выключены, нужны датчики и устройства на машине, конец дороги уводит с дороги по инерции, есть аккумулятор.
## Значения предварительные: неочевидные опции подтверждает массовый тест, поэтому каждая опция отдельная (страница «Игра», L0).
## Кампания будет собирать правила главы поверх пресета (ATTN_19), здесь три базовых.

const SIMPLE := &"simple"
const STANDARD := &"standard"
const REALISTIC := &"realistic"
const CUSTOM := &"custom"

const ORDER: Array[StringName] = [&"simple", &"standard", &"realistic"]
const TITLES := {&"simple": "Простой", &"standard": "Стандарт", &"realistic": "Реалистичный", &"custom": "Пользовательский"}


static func make(id: StringName) -> CarRules:
	var r := CarRules.new()
	r.preset = id
	match id:
		SIMPLE:
			r.virtual_controller = true
			r.distance_assist = true
			r.merge_assist = true
			r.crashes = false
			r.end_of_road = CarRules.EndOfRoad.TURN_AROUND
			r.sensors_required = false
			r.devices_required = false
			r.battery = false
			r.emergency_timeout = 10.0
		REALISTIC:
			r.virtual_controller = false
			r.distance_assist = false
			r.merge_assist = false
			r.crashes = true
			r.end_of_road = CarRules.EndOfRoad.COAST
			r.sensors_required = true
			r.devices_required = true
			r.battery = true
			r.emergency_timeout = 60.0
		_:
			r.preset = STANDARD
	return r


## Какому пресету равны опции: его id или CUSTOM, если ни одному
static func identify(r: CarRules) -> StringName:
	for id in ORDER:
		if r.same_options(make(id)):
			return id
	return CUSTOM
