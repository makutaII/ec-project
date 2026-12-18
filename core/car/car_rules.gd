class_name CarRules extends Resource

# XX claude-car A1 (новый файл)
#####################
## Правила автодорог (ATTN_28 §28.7, CS6, шаг A1; идея уровней сложности ATTN_GDD «Difficulty Levels»)
#####################
## Один ресурс на партию по образцу `DCSRules` (электрика): пишется в сейв (`CSM.save_state`), выбирается пресетом (`CarPresets`: Простой, Стандарт, Реалистичный) и применяется
## через `CSM.apply_rules`. Каждая опция независима и читается своим местом кода (ворота над существующей логикой ставятся шагами A2 и A3); правка любой опции
## переключает пресет на «custom» (`CSM.set_option`). Левостороннее движение сюда не входит: оно отдельная опция игры и от уровня не зависит (`CSM.left_hand`).
## Аналоговая и цифровая системы это то, что строит игрок (контроллеры, навесы, декодер машины), а не опция.
## Типы ворот: G1 отказ, G2 помощь, G3 последствие, G4 магия (ATTN_GDD).

## Что делает машина в конце направляющего провода. TURN_AROUND: разворачивается, если есть разворот (U-образный сегмент), иначе встаёт. HALT: встаёт.
## COAST: едет по инерции прямо и уходит с дороги (шаг D1)
enum EndOfRoad { TURN_AROUND, HALT, COAST }

## Какой пресет описывают опции: simple, standard, realistic или custom (опции правили вручную)
@export var preset: StringName = &"standard"
## G4. Цифровой контроллер не нужен объектом на столе: система «видит» машины сама (простой уровень). false: контроллер ставит игрок
@export var virtual_controller := false
## G2. Дистанция машин держится сама, хотя на машине нет ИК-датчика и нет цифрового контроллера (в «Стандарте» включена, в «Реалистичном» нужно устройство)
@export var distance_assist := true
## G2. Очередь по времени на слиянии (выезд из кармана) работает сама, без катушек, датчиков и контроллера
@export var merge_assist := true
## G3. Перекрытие кузовов даёт аварию (обе машины встают, обломок остаётся). false: машины не бьются
@export var crashes := true
## G3. После аварии виновная машина с работающим мотором продолжает давить на обломок и толкает его вдоль провода, пока обе не съедут с него (вариант b) C4). false: обе просто стоят
@export var crash_push := false
## G3. Конец дороги: разворот, остановка или уход с дороги по инерции
@export var end_of_road: EndOfRoad = EndOfRoad.HALT
## G4. Дорожные датчики и катушки обязательны (привод перевода и остановка автобуса без сенсора не работают). false: срабатывают по флагу автобуса сами
@export var sensors_required := true
## G4. Устройства на машине обязательны для своих функций (ИК-датчик дистанции, Hall). false: функции даёт игра
@export var devices_required := true
## G3. У машины аккумулятор, он разряжается и заряжается (шаг D4)
@export var battery := false
## G2. Цифровая система снимает машину, застрявшую без движения дольше этого времени, с: 0 выключено
@export_range(0.0, 600.0, 1.0, "suffix:с") var emergency_timeout := 30.0

## Ключи опций (без `preset`): по ним сравнивают с пресетом и пишут в сейв
const OPTION_KEYS: Array[StringName] = [
	&"virtual_controller", &"distance_assist", &"merge_assist", &"crashes", &"crash_push", &"end_of_road", &"sensors_required", &"devices_required", &"battery", &"emergency_timeout",
]


func to_dict() -> Dictionary:
	return {
		"preset": String(preset), "virtual_controller": virtual_controller, "distance_assist": distance_assist, "merge_assist": merge_assist,
		"crashes": crashes, "crash_push": crash_push, "end_of_road": int(end_of_road), "sensors_required": sensors_required, "devices_required": devices_required,
		"battery": battery, "emergency_timeout": emergency_timeout,
	}


## Правила из сейва. Ключей нет (сейв до CS6): «Стандарт»; значения вне диапазона приводятся к допустимым
static func from_dict(d: Dictionary) -> CarRules:
	var r := CarRules.new()
	r.preset = StringName(d.get("preset", "standard"))
	r.virtual_controller = bool(d.get("virtual_controller", r.virtual_controller))
	r.distance_assist = bool(d.get("distance_assist", r.distance_assist))
	r.merge_assist = bool(d.get("merge_assist", r.merge_assist))
	r.crashes = bool(d.get("crashes", r.crashes))
	r.crash_push = bool(d.get("crash_push", r.crash_push))
	r.end_of_road = clampi(int(d.get("end_of_road", int(r.end_of_road))), 0, 2) as EndOfRoad
	r.sensors_required = bool(d.get("sensors_required", r.sensors_required))
	r.devices_required = bool(d.get("devices_required", r.devices_required))
	r.battery = bool(d.get("battery", r.battery))
	r.emergency_timeout = clampf(float(d.get("emergency_timeout", r.emergency_timeout)), 0.0, 600.0)
	return r


## Совпадают ли опции (без `preset`) с опциями другого набора
func same_options(o: CarRules) -> bool:
	for k in OPTION_KEYS:
		if get(k) != o.get(k):
			return false
	return true
