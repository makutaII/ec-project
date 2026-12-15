class_name WireMix extends RefCounted

# XX claude-wire W10b (новый файл)
#####################
## Классификация смешения сетей на островах проводки (ATTN_23 §23.12.3, шаг W10b)
#####################
## Смешение это остров, где ярлыки клемм не совпали: рельсы с шиной, дороги с питанием. Сейчас, в «Реалистичной» (connect_policy FREE),
## провод между такими клеммами разрешён; электрического эффекта у смешения пока нет (его даст политика смешения, шаги W10c и дальше),
## поэтому здесь только определение и показ: какой это случай и почему не работает.
##
## Класс острова (Class):
##   PURE           все источники и потребители одного вида, либо нет источников, либо нет потребителей
##   FOREIGN_SINK   источник одного вида, потребитель другого (рельсы к потребителю шины)
##   CROSS_SOURCES  источники двух сетей питания (вывод рельсов и вывод шины на одном узле)
##   LOGIC_MIX      клемма дорог (логическая связь) вместе с питанием
## Если подходит несколько, берётся первый сверху из: LOGIC_MIX, CROSS_SOURCES, FOREIGN_SINK, PURE.
##
## Случаи (Case) для показа игроку, остров может сочетать несколько:
##   M1 вывод рельсов и вывод шины на одном узле
##   M2 вывод рельсов, потребитель шины
##   M3 вывод шины, клип рельсов
##   M4 клемма дорог и питание
##   M5 два вывода рельсов разных меток (не смешение, правило conflict_policy, класс остаётся PURE)
##   M6 два вывода шины разных приборов (не смешение, перемычка шины, класс остаётся PURE)
##   OTHER источник и потребитель разных видов вне перечисленного (сигналы и прочее)
## M5 и M6 сообщают, но остров смешанным не делают.

enum Class { PURE, FOREIGN_SINK, CROSS_SOURCES, LOGIC_MIX }
enum Case { M1, M2, M3, M4, M5, M6, OTHER }

const POWER_KINDS: Array = [PowerTerminal.Kind.TRACK, PowerTerminal.Kind.ACCESSORY]
const KIND_NAMES := {
	PowerTerminal.Kind.TRACK: "рельсы",
	PowerTerminal.Kind.ACCESSORY: "шина",
	PowerTerminal.Kind.SIGNAL: "сигналы",
	PowerTerminal.Kind.ROAD: "дороги",
	PowerTerminal.Kind.SUPPLY: "питание",
}
const CASE_TEXT := {
	Case.M1: "вывод рельсов и вывод шины на одном узле",
	Case.M2: "вывод рельсов подключён к потребителю шины",
	Case.M3: "вывод шины подключён к клипу рельсов",
	Case.M4: "клемма дорог соединена с питанием",
	Case.M5: "выводы рельсов разных меток на одном узле",
	Case.M6: "два вывода шины разных приборов (перемычка шины)",
	Case.OTHER: "источник и потребитель разных сетей",
}


## Разбор острова id: {"class": Class, "cases": Array[Case], "mixed": bool, "kinds": Array}. Пустой остров: PURE без случаев
static func analyze(islands: WireIslands, id: int) -> Dictionary:
	var all_kinds := islands.kinds(id)
	var src_kinds := islands.kinds(id, [PowerTerminal.Role.SRC])
	var sink_kinds := islands.kinds(id, [PowerTerminal.Role.SINK])
	var cases: Array = []
	var src_power := _power_of(src_kinds)
	if src_power.size() >= 2:
		cases.append(Case.M1)
	if src_kinds.has(PowerTerminal.Kind.TRACK) and sink_kinds.has(PowerTerminal.Kind.ACCESSORY):
		cases.append(Case.M2)
	if src_kinds.has(PowerTerminal.Kind.ACCESSORY) and sink_kinds.has(PowerTerminal.Kind.TRACK):
		cases.append(Case.M3)
	if all_kinds.has(PowerTerminal.Kind.ROAD) and not _power_of(all_kinds).is_empty():
		cases.append(Case.M4)
	# Источник и потребитель разных видов вне M1 до M4 (например сигнал с рельсами)
	var other := false
	for s in src_kinds:
		for k in sink_kinds:
			if s != k and not _covered(s, k):
				other = true
	if other:
		cases.append(Case.OTHER)
	var labels: Array = []
	var bus_hosts: Array = []
	for t in islands.sources(id):
		var pt := t as PowerTerminal
		if pt.kind == PowerTerminal.Kind.TRACK and pt.output_label > 0 and not labels.has(pt.output_label):
			labels.append(pt.output_label)
		if pt.kind == PowerTerminal.Kind.ACCESSORY and pt.host != null and not bus_hosts.has(pt.host):
			bus_hosts.append(pt.host)
	if labels.size() >= 2:
		cases.append(Case.M5)
	if bus_hosts.size() >= 2:
		cases.append(Case.M6)
	var cls := Class.PURE
	if cases.has(Case.M4):
		cls = Class.LOGIC_MIX
	elif cases.has(Case.M1):
		cls = Class.CROSS_SOURCES
	elif cases.has(Case.M2) or cases.has(Case.M3) or cases.has(Case.OTHER):
		cls = Class.FOREIGN_SINK
	return {"class": cls, "cases": cases, "mixed": cls != Class.PURE, "kinds": all_kinds}


## Строка для игрока «Смешение: ...». Пусто, если остров не смешанный и сообщать нечего
static func text(analysis: Dictionary) -> String:
	var parts: PackedStringArray = []
	for c in analysis.get("cases", []):
		if bool(analysis.get("mixed", false)) or c == Case.M5 or c == Case.M6:
			parts.append(String(CASE_TEXT[c]))
	if parts.is_empty():
		return ""
	var kinds := PackedStringArray()
	for k in analysis.get("kinds", []):
		kinds.append(String(KIND_NAMES.get(k, "?")))
	var head := "Смешение" if bool(analysis.get("mixed", false)) else "На узле"
	return "%s (%s): %s" % [head, ", ".join(kinds), "; ".join(parts)]


## Название класса для отладки и тестов
static func class_name_of(cls: int) -> String:
	return ["PURE", "FOREIGN_SINK", "CROSS_SOURCES", "LOGIC_MIX"][clampi(cls, 0, 3)]


static func _power_of(kinds: Array) -> Array:
	var res: Array = []
	for k in kinds:
		if POWER_KINDS.has(k):
			res.append(k)
	return res


## Пара (источник, потребитель) уже описана случаями M2 или M3
static func _covered(s: int, k: int) -> bool:
	return (s == PowerTerminal.Kind.TRACK and k == PowerTerminal.Kind.ACCESSORY) \
			or (s == PowerTerminal.Kind.ACCESSORY and k == PowerTerminal.Kind.TRACK)
