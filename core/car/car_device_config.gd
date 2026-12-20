class_name CarDeviceConfig extends Resource

# XX claude-car CS6 D2 (новый файл)
###########################
## Паспорт устройства машины (ATTN_28 §28.2, CS6 D2)
###########################
## Одно устройство это один ресурс-наследник в списке `CarConfig.devices` паспорта машины: CarDecoderConfig, CarIrDistanceConfig, CarHallConfig,
## CarBatteryConfig, CarChargerRxConfig, CarLightsConfig, CarSpeedLimiterConfig. В игре игрок меняет список и числа в инфопанели машины
## (C_RoadVehicle.devices, add_device, remove_device, set_device_param): правка работает с копией, паспорт не меняется. Сейв хранит список словарями (to_dict).
## Устройство одного вида на машине бывает одно. Нет декодера значит аналоговая машина (слепая). Что делает каждое устройство:
## decoder и speed_limiter работают сейчас; ir_distance (D3), battery и charger_rx (D4), hall (D5), lights (D6) пока только хранят числа.

const KIND_DECODER := &"decoder"
const KIND_IR_DISTANCE := &"ir_distance"
const KIND_HALL := &"hall"
const KIND_BATTERY := &"battery"
const KIND_CHARGER_RX := &"charger_rx"
const KIND_LIGHTS := &"lights"
const KIND_SPEED_LIMITER := &"speed_limiter"

const KINDS: Array[StringName] = [KIND_DECODER, KIND_IR_DISTANCE, KIND_HALL, KIND_BATTERY, KIND_CHARGER_RX, KIND_LIGHTS, KIND_SPEED_LIMITER]

const NAMES := {
	KIND_DECODER: "Декодер",
	KIND_IR_DISTANCE: "ИК-датчик дистанции",
	KIND_HALL: "Датчик Холла",
	KIND_BATTERY: "Аккумулятор",
	KIND_CHARGER_RX: "Приёмник зарядки",
	KIND_LIGHTS: "Свет",
	KIND_SPEED_LIMITER: "Ограничитель скорости",
}

const HINTS := {
	KIND_DECODER: "Нет декодера: машина аналоговая, слепая, подчиняется только дорожной автоматике. Цифровой декодер делает её видимой для цифровой системы (контроллер, защита).",
	KIND_IR_DISTANCE: "Держит дистанцию до машины впереди: приёмник спереди, передатчик сзади. Ведущая видна, если у неё есть передатчик и она ближе дальности. Заменяет помощь дистанции.",
	KIND_HALL: "Читает магниты дороги, когда машина их проезжает: N стоп, S предел скорости, SS снять предел, NS свет, SN смена полосы.",
	KIND_BATTERY: "Ёмкость и расход: без аккумулятора правило «Аккумулятор» не действует на эту машину, с ним мотор отключается при разряде (D4).",
	KIND_CHARGER_RX: "Принимает энергию от индукционной станции дороги, стоя или проезжая над ней (D4).",
	KIND_LIGHTS: "Фары, стоп-сигналы, поворотники (D6).",
	KIND_SPEED_LIMITER: "Механический предел скорости машины: ниже паспортной скорости.",
}


## Вид устройства (ключ KIND_*)
func kind() -> StringName:
	return &""


## Описание чисел устройства для панели: [{key, title, type (&"bool" или &"float"), min, max, step}]. По нему же to_dict и apply
func params() -> Array[Dictionary]:
	return []


## Значения в виде словаря (сейв, копия)
func to_dict() -> Dictionary:
	var d := {"kind": String(kind())}
	for p in params():
		d[String(p.key)] = get(p.key)
	return d


## Прочитать значения из словаря (числа зажимаются в пределы описания)
func apply(d: Dictionary) -> void:
	for p in params():
		var k := String(p.key)
		if not d.has(k):
			continue
		if p.type == &"bool":
			set(p.key, bool(d[k]))
		else:
			set(p.key, clampf(float(d[k]), float(p.min), float(p.max)))


## Независимая копия (правка в игре не должна менять паспорт)
func copy() -> CarDeviceConfig:
	return CarDeviceConfig.from_dict(to_dict())


## Паспорт по умолчанию для вида (null: такого вида нет)
static func for_kind(k: StringName) -> CarDeviceConfig:
	match k:
		KIND_DECODER:
			return CarDecoderConfig.new()
		KIND_IR_DISTANCE:
			return CarIrDistanceConfig.new()
		KIND_HALL:
			return CarHallConfig.new()
		KIND_BATTERY:
			return CarBatteryConfig.new()
		KIND_CHARGER_RX:
			return CarChargerRxConfig.new()
		KIND_LIGHTS:
			return CarLightsConfig.new()
		KIND_SPEED_LIMITER:
			return CarSpeedLimiterConfig.new()
	return null


static func from_dict(d: Dictionary) -> CarDeviceConfig:
	var c := CarDeviceConfig.for_kind(StringName(String(d.get("kind", ""))))
	if c != null:
		c.apply(d)
	return c
