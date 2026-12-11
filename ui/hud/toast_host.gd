class_name ToastHost extends Control

###########################
## ToastHost. Стек тостов сверху по центру (ATTN_17 §17.6.10, T1)
###########################
## Стоит корнем слоя Toasts в ui.tscn (на весь экран, мышь игнорирует). Сам регистрируется в сервисе Toasts,
## игровой код сюда не обращается: Toasts.say(...).
## Столбец шириной 480 на y 52 (под TopBar), тосты по центру, зазор 8, не больше MAX_LIVE живых сразу:
## новый вытесняет самый старый (тот плавно уходит). Тост с тем же key обновляется на месте.
## Тему получает от UI.set_ui_theme (apply_ui_theme_to), тосты наследуют её от этого узла.

const MAX_LIVE := 3
const GAP := 8
const TOP := 52.0
const COLUMN_WIDTH := 480.0

var _box: VBoxContainer


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_box = VBoxContainer.new()
	_box.name = "Stack"
	_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_box.add_theme_constant_override("separation", GAP)
	_box.anchor_left = 0.5
	_box.anchor_right = 0.5
	_box.offset_left = -COLUMN_WIDTH * 0.5
	_box.offset_right = COLUMN_WIDTH * 0.5
	_box.offset_top = TOP
	_box.offset_bottom = TOP
	_box.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_box.grow_vertical = Control.GROW_DIRECTION_END
	add_child(_box)
	Toasts.register_host(self)


func _exit_tree() -> void:
	Toasts.unregister_host(self)


## Показать сообщение (зовёт сервис Toasts)
func push(text: String, kind: StringName, seconds: float, key: StringName) -> void:
	if _box == null:
		return
	if key != &"":
		for t in _live():
			if t.key == key:
				t.update(text, kind, seconds)
				return
	var live := _live()
	while live.size() >= MAX_LIVE:
		live.pop_front().dismiss()
	var toast := Toast.new()
	toast.setup(text, kind, seconds, key)
	toast.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_box.add_child(toast)


## Снять тост по ключу; пустой ключ снимает все
func clear(key: StringName = &"") -> void:
	for t in _live():
		if key == &"" or t.key == key:
			t.dismiss()


## Сколько тостов живых (уходящие не считаются)
func live_count() -> int:
	return _live().size()


## Тексты живых тостов сверху вниз
func live_texts() -> PackedStringArray:
	var out := PackedStringArray()
	for t in _live():
		out.append(t.text)
	return out


## Вид живого тоста по ключу (для проверок), пусто если такого нет
func live_kind(key: StringName) -> StringName:
	for t in _live():
		if t.key == key:
			return t.kind
	return &""


func _live() -> Array[Toast]:
	var out: Array[Toast] = []
	if _box == null:
		return out
	for c in _box.get_children():
		var t := c as Toast
		if t != null and not t.is_dying() and not t.is_queued_for_deletion():
			out.append(t)
	return out
