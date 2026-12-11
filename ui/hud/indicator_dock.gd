class_name IndicatorDock extends SlidePanel

# XX claude-wire W9f (новый файл)
#####################
## Панель индикаторов сетей (ATTN_23 W9f)
#####################
## Самостоятельная выдвижная панель слева, как 2D-контроллер, но со своим язычком и хедером; от 2D-пульта не зависит.
## В хедере выбор сети: «DC» (рельсы, DcNetIndicator) или «Шина» (шина 12 В, BusNetIndicator); показан один индикатор.
## Занимает место от верха 2D-контроллера вверх до язычка бокового дока (с зазором 8 px): растёт по содержимому, а если места мало,
## содержимое прокручивается. SideDock лежит в HUD выше и выезжает поверх. ToolDock накрывает обоих.
## Не закрывается сама (закреплена). Выбор сети и «выдвинута или убрана» запоминаются в Settings (раздел ui).

const GAP := 8.0
const MIN_BOTTOM := 12.0

@onready var _dc_btn: Button = %DcButton
@onready var _bus_btn: Button = %BusButton
@onready var _dc: DcNetIndicator = %DcIndicator
@onready var _bus: BusNetIndicator = %BusIndicator
@onready var _scroll: ScrollContainer = %Scroll
@onready var _header: Control = %Header

var _applied := Rect2()


func _ready() -> void:
	super._ready()
	pinned = true   # индикаторы не закрываются сами
	_dc_btn.toggled.connect(_on_net_toggled.bind(&"dc"))
	_bus_btn.toggled.connect(_on_net_toggled.bind(&"bus"))
	opened.connect(func() -> void: Settings.set_value("ui", "indicators_open", true))
	closed.connect(func() -> void: Settings.set_value("ui", "indicators_open", false))
	var net := StringName(String(Settings.get_value("ui", "indicator_net", "dc")))
	if net == &"bus":
		_bus_btn.button_pressed = true
	else:
		net = &"dc"
		_dc_btn.button_pressed = true
	_select(net)
	if bool(Settings.get_value("ui", "indicators_open", true)):
		# Открыта с начала игры без выезда: язычок "<", тело на месте
		is_open = true
		position.x = 0.0
		_tab.text = "<"
	get_viewport().size_changed.connect(_reposition)
	_reposition()


func _on_net_toggled(on: bool, net: StringName) -> void:
	if on:
		_select(net)


## Выбрана сеть: показан только её индикатор
func _select(net: StringName) -> void:
	_dc.visible = net == &"dc"
	_bus.visible = net == &"bus"
	Settings.set_value("ui", "indicator_net", String(net))
	_dc.refresh()
	_bus.refresh()
	call_deferred(&"_reposition")


## Какая сеть показана: &"dc" или &"bus"
func shown_net() -> StringName:
	return &"bus" if _bus.visible else &"dc"


func _process(delta: float) -> void:
	super._process(delta)
	_reposition()   # 2D-контроллер и нижний ряд двигаются сами, следим за их местом каждый кадр


## Свободная полоса по высоте: сверху язычок бокового дока, снизу 2D-контроллер (или нижний ряд, если панели нет)
func available_span() -> Vector2:
	var vp := get_viewport().get_visible_rect().size
	var top := GAP
	var side := get_tree().get_first_node_in_group(&"side_dock") as SlidePanel
	if side != null:
		var tab := side.tab_rect()
		if tab.size != Vector2.ZERO:
			top = tab.end.y + GAP
	var bottom := vp.y - MIN_BOTTOM
	var dock := get_tree().get_first_node_in_group(&"tool_dock_view") as ToolDockView
	if dock != null and dock.occupied_height() > 0.0:
		bottom = vp.y - dock.occupied_height() - GAP
	var host := get_tree().get_first_node_in_group(&"dc_panel_host") as DCPanelHost
	if host != null and host.has_panel():
		bottom = minf(bottom, host.panel.position.y - GAP)   # панель сама стоит над нижним рядом
	return Vector2(top, maxf(bottom, top))


func _reposition() -> void:
	if _body == null or not is_inside_tree():
		return
	var span := available_span()
	var avail := span.y - span.x
	# Нужная высота: хедер плюс содержимое выбранного индикатора плюс поля
	var content_h := (_dc if _dc.visible else _bus).get_combined_minimum_size().y + 16.0
	var want := _header.get_combined_minimum_size().y + content_h
	var h := minf(want, avail)
	var rect := Rect2(0.0, span.y - h, _body.custom_minimum_size.x, h)
	if rect == _applied:
		return
	_applied = rect
	position.y = rect.position.y
	_body.custom_minimum_size.y = h
	_body.size.y = h
	_tab.position.y = 0.0
