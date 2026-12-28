class_name InfoMechTab extends InfoTab

###########################
## Блок «Механизмы», «Свет» и «Дым и пар» во вкладке «Вид»: слайдеры, открыть всё, яркость, авто (U5a.3)
###########################
## Встроен в InfoVisualTab (embed), вид в сценах layouts/blocks/mechanisms.tscn и mech_row, light_row, emit_row (ATTN_17 §17.10). Виден только у сущностей с C_Mechanisms, у которых есть механизмы
## или источники света, и у сущностей с C_Emitters (дым и пар локо: включить и сила каждого излучателя). Цвет статуса из темы (LampBad, LampWarn).

const LAYOUT := preload("res://ui/panels/info/layouts/blocks/mechanisms.tscn")
const MECH_ROW := preload("res://ui/panels/info/layouts/blocks/mech_row.tscn")
const LIGHT_ROW := preload("res://ui/panels/info/layouts/blocks/light_row.tscn")
const EMIT_ROW := preload("res://ui/panels/info/layouts/blocks/emit_row.tscn")

var _layout: Control
var _mech_rows: Dictionary = {}      # StringName -> {slider, check, enabled, status}
var _mech_drag: StringName = &""     # id механизма, чей слайдер тянут сейчас
var _light_rows: Dictionary = {}     # StringName -> {slider, check, enabled, status}
var _light_drag: StringName = &""    # id источника света, чей слайдер тянут сейчас
var _emit_rows: Dictionary = {}      # StringName -> {slider, check, level_label, status}
var _emit_drag: StringName = &""     # id излучателя, чей слайдер тянут сейчас


func _setup() -> void:
	_layout = make_layout_block(LAYOUT)
	_press("%OpenAll", _on_mech_all.bind(1.0))
	_press("%CloseAll", _on_mech_all.bind(0.0))
	_press("%LightsOn", _on_light_all.bind(1.0))
	_press("%LightsOff", _on_light_all.bind(0.0))
	_press("%EmitsOn", _on_emit_all.bind(1.0))
	_press("%EmitsOff", _on_emit_all.bind(0.0))


func _press(path: String, action: Callable) -> void:
	(_layout.get_node(path) as BaseButton).pressed.connect(action)


func can_show(entity: Entity) -> bool:
	var ec := _emit_of(entity)
	if ec != null and not ec.emits.is_empty():
		return true
	var comp := _comp_of(entity)
	return comp != null and not (comp.get_list().is_empty() and _lamps_of(entity).is_empty())


## Лампы для строк. У машины их ведёт C_CarSignals и переключатели по группам во вкладке «Машина», строки по лампе не нужны
static func _lamps_of(entity: Entity) -> Array[Dictionary]:
	var comp := _comp_of(entity)
	if comp == null or entity.has_comp(C_CarSignals):
		var none: Array[Dictionary] = []
		return none
	return comp.get_light_list()


static func _emit_of(entity: Entity) -> C_Emitters:
	if entity == null or entity.has_comp(C_Ghost):
		return null
	return entity.get_comp(C_Emitters) as C_Emitters


static func _comp_of(entity: Entity) -> C_Mechanisms:
	if entity == null or entity.has_comp(C_Ghost):
		return null
	return entity.get_comp(C_Mechanisms) as C_Mechanisms


func _get_mech_comp() -> C_Mechanisms:
	return _comp_of(target)


func _on_bind() -> void:
	_rebuild_mech_tab()


func refresh() -> void:
	_update_mech_tab()


## Пересобирает строки при смене цели
func _rebuild_mech_tab() -> void:
	for path in ["%MechList", "%LightList", "%EmitList"]:
		var list := _layout.get_node(path)
		for c in list.get_children():   # в том числе образцы из сцены
			list.remove_child(c)
			c.queue_free()
	_mech_rows.clear()
	_light_rows.clear()
	_mech_drag = &""
	_light_drag = &""
	_emit_rows.clear()
	_emit_drag = &""

	var comp := _get_mech_comp()
	var mechs: Array[Dictionary] = []
	var lamps: Array[Dictionary] = []
	if comp != null:
		mechs = comp.get_list()
		lamps = _lamps_of(target)
	var emits: Array[Dictionary] = _emit_list()

	(_layout.get_node("%MechGroup") as Control).visible = not mechs.is_empty()
	(_layout.get_node("%LightGroup") as Control).visible = not lamps.is_empty()
	(_layout.get_node("%LightSep") as Control).visible = not mechs.is_empty()
	(_layout.get_node("%EmitGroup") as Control).visible = not emits.is_empty()
	(_layout.get_node("%EmitSep") as Control).visible = not (mechs.is_empty() and lamps.is_empty())
	for item in mechs:
		_add_mech_row(item)
	for item in lamps:
		_add_light_row(item)
	for item in emits:
		_add_emit_row(item)
	_update_mech_tab()


## Карточка строки из сцены: название слева, статус справа, ниже элементы управления (U5a.3)
func _new_row(scene: PackedScene, list_path: String, title_text: String) -> Control:
	var card := scene.instantiate() as Control
	var title := card.get_node("%Title") as Label
	title.text = title_text
	title.tooltip_text = title_text
	_layout.get_node(list_path).add_child(card)
	return card


func _add_mech_row(item: Dictionary) -> void:
	var id: StringName = item.id
	var card := _new_row(MECH_ROW, "%MechList", item.title)
	var slider := card.get_node("%Slider") as Range
	(slider as Slider).drag_started.connect(func(): _mech_drag = id)
	(slider as Slider).drag_ended.connect(func(_changed): _mech_drag = &"")
	slider.max_value = 1.0   # предел и шаг ставит код, а не сцена
	slider.step = 0.01
	slider.value_changed.connect(func(v):
		if _mech_drag == id:
			_send_mech(id, v))
	var check := card.get_node("%Check") as BaseButton
	check.toggled.connect(func(on): _send_mech(id, 1.0 if on else 0.0))
	var en := card.get_node("%Enabled") as BaseButton
	en.toggled.connect(func(on):
		var comp := _get_mech_comp()
		if comp: comp.set_enabled(id, on))
	_mech_rows[id] = {"slider": slider, "check": check, "enabled": en, "status": card.get_node("%Status") as Label}


## Слайдер = яркость: множитель к energy из конфига (0..GAIN_MAX). Включение и выключение - кнопка "Горит"
func _add_light_row(item: Dictionary) -> void:
	var id: StringName = item.id
	var card := _new_row(LIGHT_ROW, "%LightList", item.title)
	var slider := card.get_node("%Slider") as Slider
	slider.max_value = LightConfig.GAIN_MAX
	slider.drag_started.connect(func(): _light_drag = id)
	slider.drag_ended.connect(func(_changed): _light_drag = &"")
	slider.step = 0.05
	slider.value_changed.connect(func(v):
		if _light_drag == id:
			_send_light_gain(id, v))
	var check := card.get_node("%Check") as BaseButton
	check.toggled.connect(func(on): _send_light(id, 1.0 if on else 0.0))
	var auto := card.get_node("%Auto") as BaseButton
	auto.pressed.connect(func(): _send_light_auto(id))
	var en := card.get_node("%Enabled") as BaseButton
	en.toggled.connect(func(on):
		var comp := _get_mech_comp()
		if comp: comp.set_light_enabled(id, on))
	_light_rows[id] = {"slider": slider, "gain_label": card.get_node("%Gain") as Label, "check": check, "auto": auto, "enabled": en, "status": card.get_node("%Status") as Label}


func _emit_list() -> Array[Dictionary]:
	var res: Array[Dictionary] = []
	var ec := _emit_of(target)
	if ec != null:
		res = ec.get_list()
	return res


## Строка излучателя: слайдер «сила» (множитель к силе по тяге) и кнопка «Работает»
func _add_emit_row(item: Dictionary) -> void:
	var id: StringName = item.id
	var card := _new_row(EMIT_ROW, "%EmitList", item.title)
	var slider := card.get_node("%Slider") as Slider
	slider.drag_started.connect(func(): _emit_drag = id)
	slider.drag_ended.connect(func(_changed): _emit_drag = &"")
	slider.max_value = 1.0
	slider.step = 0.05
	slider.value_changed.connect(_on_emit_slider.bind(id))
	var check := card.get_node("%Check") as BaseButton
	check.toggled.connect(func(on): _send_emit(id, 1.0 if on else 0.0))
	_emit_rows[id] = {"slider": slider, "check": check, "level_label": card.get_node("%Level") as Label, "status": card.get_node("%Status") as Label}


func _on_emit_slider(v: float, id: StringName) -> void:
	if _emit_drag == id:
		_send_emit_gain(id, v)


func _update_emit_rows() -> void:
	for item in _emit_list():
		var r: Dictionary = _emit_rows.get(item.id, {})
		if r.is_empty():
			continue
		if _emit_drag != item.id:
			r.slider.set_value_no_signal(item.gain)
		r.slider.editable = item.enabled
		r.check.set_pressed_no_signal(item.enabled)
		r.level_label.text = "%d%%" % roundi(item.gain * 100.0)
		if item.culled:
			_set_status(r.status, "качество", &"LampWarn", "Выключено настройками качества графики (QualityPreset.emitter_scale)")
		elif not item.enabled:
			_set_status(r.status, "выкл")
		elif item.level > 0.02:
			_set_status(r.status, "%d%%" % roundi(item.level * 100.0), &"", "Текущая сила" + (" (выхлопы в такт колеса)" if item.chuff else ""))
		else:
			_set_status(r.status, "ждёт", &"", "Нет тяги или питания: не дымит")


## Пока вкладка открыта. Только синхронизация вида, команд не шлёт (set_*_no_signal)
func _update_mech_tab() -> void:
	_update_emit_rows()
	var comp := _get_mech_comp()
	if comp == null:
		return
	_update_light_rows(comp)
	for item in comp.get_list():
		var r: Dictionary = _mech_rows.get(item.id, {})
		if r.is_empty():
			continue
		var usable: bool = item.enabled and item.found
		if _mech_drag != item.id:
			r.slider.set_value_no_signal(item.t)
		r.slider.editable = usable
		r.check.set_pressed_no_signal(item.target > 0.5)
		r.check.disabled = not usable
		r.enabled.set_pressed_no_signal(item.enabled)
		r.enabled.disabled = not item.found
		if not item.found:
			_set_status(r.status, "нет части", &"LampBad", "В модели нет части этого механизма")
		else:
			_set_status(r.status, "..." if item.moving else "%d%%" % roundi(item.t * 100.0))


func _update_light_rows(comp: C_Mechanisms) -> void:
	for item in comp.get_light_list():
		var r: Dictionary = _light_rows.get(item.id, {})
		if r.is_empty():
			continue
		var usable: bool = item.enabled and item.found
		var has_rule: bool = item.rule != LightConfig.Rule.COMMAND
		if _light_drag != item.id:
			r.slider.set_value_no_signal(item.gain)
		r.slider.editable = usable
		r.gain_label.text = "%d%%" % roundi(item.gain * 100.0)
		r.check.set_pressed_no_signal(item.target > 0.5)
		r.check.disabled = not usable
		r.auto.disabled = not (usable and has_rule and item.manual)
		r.enabled.set_pressed_no_signal(item.enabled)
		r.enabled.disabled = not item.found
		if not item.found:
			_set_status(r.status, "нет света", &"LampBad", "В модели нет этого источника света")
		elif item.no_power and item.target > 0.5:
			_set_status(r.status, "нет тока", &"LampWarn", "Нет питания: свет не горит")
		elif item.culled:
			var q: QualityPreset = GFX.get_quality()
			_set_status(r.status, "свечение" if (q and q.entity_light_emissive_only) else "бюджет", &"LampWarn",
				"Источник света отключён настройками качества: только свечение" if (q and q.entity_light_emissive_only) else "Источник света отключён по бюджету источников")
		elif item.changing:
			_set_status(r.status, "...")
		elif has_rule:
			_set_status(r.status, "ручн." if item.manual else "авто")
		else:
			_set_status(r.status, "%d%%" % roundi(item.t * 100.0))


## Подпись статуса: текст, вариация темы (пусто = обычный цвет) и подсказка с полным текстом
static func _set_status(label: Label, text: String, variation: StringName = &"", tip: String = "") -> void:
	label.text = text
	label.tooltip_text = tip
	if label.theme_type_variation != variation:
		label.theme_type_variation = variation


func _send_light(id: StringName, state: float) -> void:
	if target:
		target.send_event("on_light_set", {"id": id, "state": state})


func _send_light_gain(id: StringName, gain: float) -> void:
	if target:
		target.send_event("on_light_gain", {"id": id, "gain": gain})


func _send_light_auto(id: StringName) -> void:
	if target:
		target.send_event("on_light_auto", {"id": id})


func _on_light_all(state: float) -> void:
	var comp := _get_mech_comp()
	if comp == null:
		return
	for item in comp.get_light_list():
		_send_light(item.id, state)


func _send_emit(id: StringName, state: float) -> void:
	if target:
		target.send_event("on_emitter_set", {"id": id, "state": state})


func _send_emit_gain(id: StringName, gain: float) -> void:
	if target:
		target.send_event("on_emitter_gain", {"id": id, "gain": gain})


func _on_emit_all(state: float) -> void:
	for item in _emit_list():
		_send_emit(item.id, state)


func _send_mech(id: StringName, state: float) -> void:
	if target:
		target.send_event("on_mechanism_set", {"id": id, "state": state})


func _on_mech_all(state: float) -> void:
	var comp := _get_mech_comp()
	if comp == null:
		return
	for item in comp.get_list():
		_send_mech(item.id, state)
