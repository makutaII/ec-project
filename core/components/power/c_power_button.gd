class_name C_PowerButton extends C_PowerDevice

# XX claude-wire W9b (новый файл)
#####################
## Кнопка (ATTN_23 W9b)
#####################
## Замыкает вход с выходом. Без фиксации: нажатие замыкает на HOLD_S секунд и размыкает само (импульс); с фиксацией: нажатие переключает (замкнута или
## разомкнута). Работает и с пультом рельсов (клеммы TRACK), и с пультом шины (ACCESSORY): галочка «Шина 12 В» в «Настройках», пока нет проводов.
## Вход зелёный (DEV_IN), выход DEV_OUT. Ручка зелёная, когда замкнута.

## Сколько держится замыкание без фиксации, с
const HOLD_S := 0.4

var latching := false
var accessory := false
var closed := false
var _t := 0.0


func title() -> String:
	return "Кнопка"


func positions() -> int:
	return 0


func state_text() -> String:
	return "%s, %s" % ["замкнута" if closed else "разомкнута", "с фиксацией" if latching else "без фиксации"]


func _build_terminals() -> void:
	term_kind = PowerTerminal.Kind.ACCESSORY if accessory else PowerTerminal.Kind.TRACK
	_add_term(&"in", PowerTerminal.Role.DEV_IN, -1.1)
	_add_term(&"out", PowerTerminal.Role.DEV_OUT, 1.1)


## Выход проводит на вход, пока кнопка замкнута
func _links_of(t: PowerTerminal) -> Array:
	if t != term(&"out") or not closed:
		return []
	var src := term(&"in")
	return [] if src == null else [{"terminal": src, "flip": false, "via": self}]


func activate() -> void:
	if latching:
		closed = not closed
	else:
		closed = true
		_t = HOLD_S
	_changed()


func _process(delta: float) -> void:
	if latching or not closed:
		return
	_t -= delta
	if _t <= 0.0:
		closed = false
		_changed()


func _knob_color() -> Color:
	return Color(0.2, 0.85, 0.3) if closed else Color(0.55, 0.55, 0.6)


## Режим с фиксацией. Без фиксации замкнутая кнопка размыкается
func set_latching(on: bool) -> void:
	if on == latching:
		return
	latching = on
	closed = false
	_t = 0.0
	_changed()


## Вид клемм. Возвращает причину отказа или пусто
func set_accessory(on: bool) -> String:
	if on == accessory:
		return ""
	if _any_wire():
		return "Сначала отключите провода: вид клемм меняется у всей кнопки"
	accessory = on
	_apply_term_kind(PowerTerminal.Kind.ACCESSORY if on else PowerTerminal.Kind.TRACK)
	_changed()
	return ""


func save_data() -> Dictionary:
	return {"latching": latching, "accessory": accessory, "closed": closed and latching}


func load_data(d: Dictionary) -> void:
	latching = bool(d.get("latching", latching))
	set_accessory(bool(d.get("accessory", accessory)))
	closed = bool(d.get("closed", false)) and latching
	_changed()
