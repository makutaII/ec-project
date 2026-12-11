class_name Toast extends PanelContainer

###########################
## Toast. Одно короткое сообщение сверху (ATTN_17 §17.6.10, T1)
###########################
## Только вид и время жизни. Что показывать и сколько штук держать решают Toasts (сервис) и ToastHost (стек).
## Знак статуса и цвет из темы: Lamp* (LampOn, LampWarn, LampBad), предупреждение на PanelWarn.
## Ширина 360–480 по тексту, дальше перенос. Появление 200 мс (сдвиг на 12 px вниз и fade), исчезновение 200 мс.
## Пока курсор над тостом, таймер стоит; после ухода тост живёт ещё не меньше HOVER_MIN_LEFT секунд.
## Построен кодом (сцены нет), как InfoToolTip.

const INFO := &"info"
const OK := &"ok"
const WARN := &"warn"
const BAD := &"bad"

const FADE_SEC := 0.2
const SLIDE_PX := 12.0
const MIN_WIDTH := 360.0
const MAX_WIDTH := 480.0
const PAD_X := 10.0
const PAD_Y := 8.0
const GAP := 8.0
const SIGN_WIDTH := 14.0
const BORDER := 2.0
const FONT_SIZE := 14
const HOVER_MIN_LEFT := 1.0
## Знак статуса перед текстом: ● норма, ! предупреждение, × отказ (у INFO знака нет)
const SIGNS := {OK: "●", WARN: "!", BAD: "×"}
## Вариации Label в теме для цвета знака
const SIGN_STYLES := {OK: &"LampOn", WARN: &"LampWarn", BAD: &"LampBad"}

var key: StringName = &""
var kind: StringName = INFO
var text := ""

var _left := 3.0
var _sticky := false
var _hover := false
var _dying := false
var _margin: MarginContainer
var _sign: Label
var _label: Label
var _tween: Tween


func _init() -> void:
	name = "Toast"
	process_mode = Node.PROCESS_MODE_ALWAYS
	mouse_filter = Control.MOUSE_FILTER_PASS   # ловим наведение, клики в мир не глотаем
	_margin = MarginContainer.new()
	_margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_margin)
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", int(GAP))
	_margin.add_child(row)
	_sign = Label.new()
	_sign.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_sign.custom_minimum_size.x = SIGN_WIDTH
	_sign.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_sign.add_theme_font_size_override("font_size", FONT_SIZE)
	row.add_child(_sign)
	_label = Label.new()
	_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_label.add_theme_font_size_override("font_size", FONT_SIZE)
	row.add_child(_label)
	mouse_entered.connect(_on_hover.bind(true))
	mouse_exited.connect(_on_hover.bind(false))


## Задать содержимое до add_child. seconds <= 0: висит, пока не снимут
func setup(new_text: String, new_kind: StringName, seconds: float, new_key: StringName) -> void:
	key = new_key
	_set_content(new_text, new_kind, seconds)


## Живой тост с тем же ключом: новый текст и вид, таймер заново
func update(new_text: String, new_kind: StringName, seconds: float) -> void:
	_set_content(new_text, new_kind, seconds)


func is_dying() -> bool:
	return _dying


## Плавно убрать (200 мс) и освободить
func dismiss() -> void:
	if _dying:
		return
	_dying = true
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	if _tween != null:
		_tween.kill()
	_tween = create_tween()
	_tween.tween_property(self, "modulate:a", 0.0, FADE_SEC)
	_tween.tween_callback(queue_free)


func _ready() -> void:
	_apply()   # шрифт темы известен только в дереве
	modulate.a = 0.0
	_tween = create_tween().set_parallel(true).set_trans(Tween.TRANS_QUART).set_ease(Tween.EASE_OUT)
	_tween.tween_property(self, "modulate:a", 1.0, FADE_SEC)
	# Сдвиг только визуальный (внутри контейнера position менять нельзя); нет такого свойства в сборке: одно появление
	if "offset_transform_position" in self:
		set("offset_transform_position", Vector2(0.0, -SLIDE_PX))
		_tween.tween_property(self, "offset_transform_position:y", 0.0, FADE_SEC)


func _process(delta: float) -> void:
	if _dying or _sticky or _hover:
		return
	_left -= delta
	if _left <= 0.0:
		dismiss()


func _set_content(new_text: String, new_kind: StringName, seconds: float) -> void:
	text = new_text
	kind = new_kind if SIGNS.has(new_kind) or new_kind == INFO else INFO
	_sticky = seconds <= 0.0
	_left = seconds
	_apply()


func _on_hover(on: bool) -> void:
	_hover = on
	if not on:
		_left = maxf(_left, HOVER_MIN_LEFT)


## Вид по виду сообщения и ширина по тексту
func _apply() -> void:
	theme_type_variation = &"PanelWarn" if kind == WARN else &""
	# У PanelWarn отступы заданы стилем темы, у обычной панели их нет
	var pad_x := 0 if kind == WARN else int(PAD_X)
	var pad_y := 0 if kind == WARN else int(PAD_Y)
	_margin.add_theme_constant_override("margin_left", pad_x)
	_margin.add_theme_constant_override("margin_right", pad_x)
	_margin.add_theme_constant_override("margin_top", pad_y)
	_margin.add_theme_constant_override("margin_bottom", pad_y)
	var has_sign := SIGNS.has(kind)
	_sign.visible = has_sign
	if has_sign:
		_sign.text = SIGNS[kind]
		_sign.theme_type_variation = SIGN_STYLES[kind]
	_label.text = text
	var sign_w := (SIGN_WIDTH + GAP) if has_sign else 0.0
	var chrome := 2.0 * PAD_X + sign_w + BORDER
	var widest := 0.0
	var font := _label.get_theme_font("font", "Label")
	if font != null:
		widest = font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, FONT_SIZE).x
	var width := clampf(widest + chrome, MIN_WIDTH, MAX_WIDTH)
	# Ширина текста задана явно: у Label с переносом при нулевой ширине высота считается по одной букве в строке
	_label.custom_minimum_size.x = width - chrome
	custom_minimum_size.x = width
	reset_size.call_deferred()
