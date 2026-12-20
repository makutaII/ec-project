class_name DCSPresets extends RefCounted

#####################
## Пресеты правил электрики (ATTN_10 §10.5.11, D7)
#####################
## «Простая» P0: виртуальная проводка, без токов и защиты, без изостыков. «Стандарт» P1: как после D3.
## «Реалистичная» P2: проводка обязательна, конфликт выводов отключает оба, защита с ручным сбросом.
## Соединение клемм (W10r): «Простая» и «Стандарт» STRICT (разные сети не соединяются), «Реалистичная» FREE.
## XX claude-wire W10s (решение D-10, вариант а): в «Простой» проводки нет совсем (wiring_enabled = false): кнопки «Провод» и клемм нет, всё
## питается виртуально.
## Кампания будет собирать правила главы поверх пресета (ATTN_19), здесь только три базовых.

const SIMPLE := &"simple"
const STANDARD := &"standard"
const REALISTIC := &"realistic"
const CUSTOM := &"custom"   # XX claude-diff L0

const ORDER: Array[StringName] = [&"simple", &"standard", &"realistic"]
const TITLES := {&"simple": "Простая", &"standard": "Стандарт", &"realistic": "Реалистичная"}


static func make(id: StringName) -> DCSRules:
	var r := DCSRules.new()
	r.preset = id
	match id:
		SIMPLE:
			r.fidelity = DCSRules.Fidelity.P0
			r.wiring_required = false
			r.supply_required = false
			r.conflict_policy = 0
			r.short_protection = DCSRules.ShortProtection.NONE
			r.gaps_enabled = false
			r.load_for_lights = false
			r.wiring_enabled = false   # XX claude-wire W10s
		REALISTIC:
			r.fidelity = DCSRules.Fidelity.P2
			r.wiring_required = true
			r.supply_required = true
			r.conflict_policy = 1
			r.short_protection = DCSRules.ShortProtection.MANUAL
			r.gaps_enabled = true
			r.overheat = true
			r.dcc_enabled = true
			r.load_for_lights = true
			r.connect_policy = DCSRules.ConnectPolicy.FREE   # XX claude-wire W10r: только «Реалистичная» соединяет разные сети
		_:
			r.preset = STANDARD
	return r


## XX claude-diff L0: какому пресету равны опции: его id или CUSTOM, если ни одному
static func identify(r: DCSRules) -> StringName:
	for id in ORDER:
		if r.same_options(make(id)):
			return id
	return CUSTOM
