class_name DCSRules extends Resource

#####################
## Правила электрики макета (ATTN_10 §10.5.11, D7)
#####################
## Один ресурс на партию: пишется в сейв (`PGM.save_state`), выбирается пресетом (`DCSPresets`) и применяется
## через `PGM.apply_rules`. Читают: PGM (проводка, конфликт, защита), PowerSolver (токи, лимиты, сеть), RailNetBuilder (изостыки), UI.
## Поля overheat, common_rail, dcc_enabled пока только хранятся (их читают D8, D9 и будущая тепловая модель).

## P0: токи и лимиты не считаются, защиты нет, КЗ полярности только обнуляет цепь. P1: токи, лимиты, защита (D3). P2: как P1, строгие режимы
enum Fidelity { P0, P1, P2 }
## NONE: защиты нет. AUTO: сработавший вывод сам возвращается через `AUTO_RESET_S`, если причины нет. MANUAL: только сброс игроком
enum ShortProtection { NONE, AUTO, MANUAL }

## XX claude-wire W10r: какие клеммы можно соединить проводом. STRICT: только одного вида (рельсы с рельсами, шина с шиной), острова разных
## типов не соединяются. FREE: любые две разные клеммы, смешение сетей разбирает политика смешения (ATTN_23 §23.12)
enum ConnectPolicy { STRICT, FREE }

## XX claude-wire W10c: что делать со смешением сетей (только при ConnectPolicy.FREE, то есть в «Реалистичной»). ISOLATE «защита»:
## потребитель чужой сети не питается (причина «чужая сеть»), выводы двух сетей на одном узле отключаются защитой с причиной `mix`
## (при ShortProtection.NONE защиты нет: только показ). XX claude-wire W10d: PHYSICAL «предсказуемое поведение»: потребитель шины на выводе
## рельсов работает от модуля напряжения (M2), а при выводах двух сетей на одном узле отключается защитой более слабый (M1), сильный держит узел.
## Клип рельсов на выводе шины остаётся без питания, как при ISOLATE (M3, решение D-2). DAMAGE не нужен (решение D-4)
enum MixPolicy { ISOLATE, PHYSICAL }

## Секунд до автосброса защиты при ShortProtection.AUTO
const AUTO_RESET_S := 3.0

@export var preset: StringName = &"standard"
@export var fidelity: Fidelity = Fidelity.P1
## Клип без провода обесточен (физическая проводка обязательна)
@export var wiring_required := false
## Источники с needs_supply мертвы без питающей сети (PGM.mains)
@export var supply_required := true
## Политика конфликта выводов: 0 MERGE, 1 TRIP (PGM.ConflictPolicy)
@export var conflict_policy := 0
@export var short_protection: ShortProtection = ShortProtection.MANUAL
## Изостыки работают и доступны в UI; false: рельсы одного связного участка всегда одна цепь
@export var gaps_enabled := true
@export var overheat := false
@export var common_rail := false
@export var dcc_enabled := false
## Свет вагонов и домов нагружает вывод
@export var load_for_lights := false
## XX claude-wire W10r: соединение клемм проводом. «Простая» и «Стандарт» STRICT, «Реалистичная» FREE
@export var connect_policy: ConnectPolicy = ConnectPolicy.STRICT
## XX claude-wire W10c: политика смешения сетей, действует при connect_policy FREE
@export var mix_policy: MixPolicy = MixPolicy.ISOLATE
## XX claude-wire W10s: проводка есть в игре. false («Простая»): кнопки «Провод» и клемм нет, готовые провода скрыты и ничего не проводят,
## всё питается виртуально (по метке пульта, шина питает потребителей). Провода остаются в партии и возвращаются, когда проводку включили
@export var wiring_enabled := true

## XX claude-diff L0: ключи опций (без `preset`): по ним сравнивают с пресетом
const OPTION_KEYS: Array[StringName] = [
	&"fidelity", &"wiring_required", &"supply_required", &"conflict_policy", &"short_protection", &"gaps_enabled", &"overheat",
	&"common_rail", &"dcc_enabled", &"load_for_lights", &"connect_policy", &"mix_policy", &"wiring_enabled",
]


func to_dict() -> Dictionary:
	return {
		"preset": String(preset), "fidelity": int(fidelity), "wiring_required": wiring_required,
		"supply_required": supply_required, "conflict_policy": conflict_policy,
		"short_protection": int(short_protection), "gaps_enabled": gaps_enabled, "overheat": overheat,
		"common_rail": common_rail, "dcc_enabled": dcc_enabled, "load_for_lights": load_for_lights,
		"connect_policy": int(connect_policy), "mix_policy": int(mix_policy), "wiring_enabled": wiring_enabled,
	}


static func from_dict(d: Dictionary) -> DCSRules:
	var r := DCSRules.new()
	r.preset = StringName(d.get("preset", "custom"))
	r.fidelity = clampi(int(d.get("fidelity", 1)), 0, 2) as Fidelity
	r.wiring_required = bool(d.get("wiring_required", false))
	r.supply_required = bool(d.get("supply_required", true))
	r.conflict_policy = clampi(int(d.get("conflict_policy", 0)), 0, 1)
	r.short_protection = clampi(int(d.get("short_protection", 2)), 0, 2) as ShortProtection
	r.gaps_enabled = bool(d.get("gaps_enabled", true))
	r.overheat = bool(d.get("overheat", false))
	r.common_rail = bool(d.get("common_rail", false))
	r.dcc_enabled = bool(d.get("dcc_enabled", false))
	r.load_for_lights = bool(d.get("load_for_lights", false))
	# Сейв без поля (до W10r): «Реалистичная» соединяла всё, остальные пресеты теперь строгие
	var default_connect := ConnectPolicy.FREE if r.preset == &"realistic" else ConnectPolicy.STRICT
	r.connect_policy = clampi(int(d.get("connect_policy", int(default_connect))), 0, 1) as ConnectPolicy
	r.mix_policy = clampi(int(d.get("mix_policy", 0)), 0, MixPolicy.size() - 1) as MixPolicy   # W10c, W10d: ISOLATE или PHYSICAL
	# Сейв без поля (до W10s): проводка была везде, кроме новой «Простой»
	r.wiring_enabled = bool(d.get("wiring_enabled", r.preset != &"simple"))
	return r


## XX claude-diff L0: совпадают ли опции (без `preset`) с опциями другого набора
func same_options(o: DCSRules) -> bool:
	for k in OPTION_KEYS:
		if get(k) != o.get(k):
			return false
	return true
