class_name C_BlockSelector extends C_PowerDevice

#####################
## Универсальный переключатель (бывший селектор блоков) (ATTN_12, ATTN_23 W9b)
#####################
## Выбирает один из 2-4 входов и соединяет его с выходом, положение 0 разомкнуто. Работает и с пультом рельсов (клеммы TRACK), и с пультом шины
## аксессуаров (клеммы ACCESSORY): переключается галочкой «Шина 12 В» в «Настройках», пока нет проводов. Вход зелёный (DEV_IN), выход DEV_OUT.
## Паспорт и ключ прежние (block_selector_01): старые сейвы читаются как переключатель на два входа для рельсов.

const MIN_INPUTS := 2
const MAX_INPUTS := 4
## Расстояние между клеммами по оси X корпуса, u
const SPACING := 1.1
const KEYS: Array[StringName] = [&"in_a", &"in_b", &"in_c", &"in_d"]
const LETTERS := "ABCD"

## Число входов
var inputs := 2
## Клеммы на шину аксессуаров вместо рельсовой проводки
var accessory := false


func title() -> String:
	return "Универсальный переключатель"


func positions() -> int:
	return inputs + 1


func pos_text(p: int) -> String:
	return "выкл" if p <= 0 else "вход %s" % LETTERS[p - 1]


func state_text() -> String:
	return "%s (%d вх., %s)" % [pos_text(pos), inputs, "шина 12 В" if accessory else "рельсы"]


func _x(i: int) -> float:
	return (float(i) - float(inputs) * 0.5) * SPACING


func _build_terminals() -> void:
	term_kind = PowerTerminal.Kind.ACCESSORY if accessory else PowerTerminal.Kind.TRACK
	inputs = clampi(inputs, MIN_INPUTS, MAX_INPUTS)
	for i in inputs:
		_add_term(KEYS[i], PowerTerminal.Role.DEV_IN, _x(i))
	_add_term(&"out", PowerTerminal.Role.DEV_OUT, _x(inputs))


## Выход проводит от выбранного входа
func _links_of(t: PowerTerminal) -> Array:
	if t != term(&"out") or pos <= 0 or pos > inputs:
		return []
	var src := term(KEYS[pos - 1])
	return [] if src == null else [{"terminal": src, "flip": false, "via": self}]


func _knob_color() -> Color:
	var cols := [Color(0.55, 0.55, 0.6), Color(0.2, 0.85, 0.3), Color(0.25, 0.55, 1.0), Color(1.0, 0.65, 0.15), Color(0.75, 0.4, 0.95)]
	return cols[clampi(pos, 0, cols.size() - 1)]


## Число входов 2..4. Возвращает причину отказа или пусто: убрать можно только входы без проводов
func set_inputs(n: int) -> String:
	n = clampi(n, MIN_INPUTS, MAX_INPUTS)
	if n == inputs:
		return ""
	var old := inputs
	if n < old:
		for i in range(n, old):
			if term(KEYS[i]) != null and term(KEYS[i]).has_wire():
				return "Вход %s занят проводом: сначала отключите его" % LETTERS[i]
		# выход переезжает на новое место, его провод остаётся: переносим по клеммам ниже
		for i in range(n, old):
			_remove_term(KEYS[i])
	inputs = n
	if n > old:
		for i in range(old, n):
			_add_term(KEYS[i], PowerTerminal.Role.DEV_IN, _x(i))
	for i in inputs:
		var t := term(KEYS[i])
		if t != null:
			_move_term(t, KEYS[i], _x(i))
	var out := term(&"out")
	if out != null:
		_move_term(out, &"out", _x(inputs))
	if pos > inputs:
		pos = 0
	_collect_meshes()
	_changed()
	return ""


## Вид клемм. Возвращает причину отказа или пусто: у переключателя с проводами вид не меняют
func set_accessory(on: bool) -> String:
	if on == accessory:
		return ""
	if _any_wire():
		return "Сначала отключите провода: вид клемм меняется у всего переключателя"
	accessory = on
	_apply_term_kind(PowerTerminal.Kind.ACCESSORY if on else PowerTerminal.Kind.TRACK)
	_changed()
	return ""


func save_data() -> Dictionary:
	return {"pos": pos, "inputs": inputs, "accessory": accessory}


func load_data(d: Dictionary) -> void:
	set_inputs(int(d.get("inputs", inputs)))
	set_accessory(bool(d.get("accessory", accessory)))
	pos = clampi(int(d.get("pos", pos)), 0, inputs)
	_changed()
