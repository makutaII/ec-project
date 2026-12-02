class_name RideHud extends CanvasLayer

###########################
## Панель заезда режима Coaster (ATTN_27 §27.8, шаг C9)
###########################
## Собирается кодом (сцену не правим, значки не используем: шрифт интерфейса их может не знать): кнопка «Заезд / Строить», кнопка «Заново», строка состояния, показатели и лучшее время сессии.
## Сама ничего не решает: нажатия уходят сигналами в RideSession, тексты берёт у RideRun (status_text, metrics_text).
## Место: правый верхний угол под верхней панелью; сдвиг правится константами.

signal toggle_requested
signal restart_requested

const LAYER := 5
const MARGIN_TOP := 64.0
const MARGIN_RIGHT := 16.0
const WIDTH := 330.0

var _panel: PanelContainer
var _toggle: Button
var _restart: Button
var _status: Label
var _metrics: Label
var _best: Label


func _ready() -> void:
	layer = LAYER
	_panel = PanelContainer.new()
	_panel.name = "RidePanel"
	_panel.anchor_left = 1.0
	_panel.anchor_right = 1.0
	_panel.offset_right = -MARGIN_RIGHT
	_panel.offset_top = MARGIN_TOP
	_panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_panel.custom_minimum_size = Vector2(WIDTH, 0.0)
	add_child(_panel)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	_panel.add_child(box)

	var row := HBoxContainer.new()
	box.add_child(row)
	_toggle = _button("Заезд", toggle_requested)
	_toggle.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(_toggle)
	_restart = _button("Заново", restart_requested)
	row.add_child(_restart)

	_status = _label(box)
	_metrics = _label(box)
	_best = _label(box)
	refresh(false, RideRun.new(), 0.0)


func set_shown(on: bool) -> void:
	visible = on


## Обновить тексты. ride: состояние «Заезд» (иначе «Строить»), run: текущий заезд, best: лучшее время сессии (0: нет)
func refresh(ride: bool, run: RideRun, best: float) -> void:
	if _panel == null:
		return
	_toggle.text = "Строить" if ride else "Заезд"
	_restart.visible = ride
	_status.text = run.status_text() if ride else "Строить: вагоны стоят, трассу можно менять"
	_metrics.visible = ride and run.phase != RideRun.Phase.IDLE
	_metrics.text = run.metrics_text()
	_best.visible = best > 0.0
	_best.text = "Лучшее время за сессию: %s" % RideRun.format_time(best)


func _button(text: String, sig: Signal) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE   # пробел и стрелки не должны нажимать кнопку
	b.pressed.connect(func() -> void: sig.emit())
	return b


func _label(parent: Control) -> Label:
	var l := Label.new()
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size = Vector2(WIDTH - 16.0, 0.0)
	parent.add_child(l)
	return l
