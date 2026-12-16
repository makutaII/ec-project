extends "res://core/library/workspace/workspace.gd"

# XX claude-library (новый файл)
########################
## Покраска: грунт по зонам, кисть, исполнения модели (ATTN_22 §22.7.2.1, шаги L3 и C2.1)
########################
## Два режима. «Заливка зон»: правит screen.variant (буфер исполнения текущей модели) и сразу применяет его к мешам
## кузова (screen.apply_variant); зоны: «Весь корпус» и каждая поверхность каждого меша (PaintZones).
## «Кисть»: рисует в слой краски по UV2 (PaintEngine): кисть, аэрограф, ластик; ЛКМ рисует, ПКМ вращает.
## Мазки кисти пока не входят в исполнение (сохранение и игра: шаг C2.1b): при выборе другой модели они пропадают.
## Уровни paint.level: 0 покраска выключена; 1 только цвет зоны; 2 плюс отделка, кроющая/лессировка и кисть.
## Исполнения хранятся JSON в user://library/variants/ (VariantIO); «Сохранить» обновляет открытое исполнение,
## «Как новое» создаёт копию. Несохранённые правки теряются при выборе другой модели.

const MODE_ZONES := 0
const MODE_BRUSH := 1
const WHEEL_SIZE_FACTOR := 1.1        # Alt + колесо: размер кисти во столько раз за щелчок
const WHEEL_STEP_HARD := 5.0          # Ctrl + колесо: жёсткость, процентов за щелчок
const WHEEL_STEP_FLOW := 5.0          # Shift + колесо: поток, процентов за щелчок
const WHEEL_STEP_ANGLE := 5.0         # режим «Надписи», Shift + колесо: поворот, градусов за щелчок
const MODE_INSCRIPTIONS := 2   # надписи (I7a): свой режим, не зависит от движка кисти и UV2
const STROKE_MAX_STEPS := 24    # штампов за одно движение мыши (шаг задаёт инструмент: spacing)

const PALETTE := [
	["Белый", "#f2f2f0"], ["Чёрный", "#1b1b1d"], ["Серый", "#7d7f82"], ["Красный", "#c0392b"],
	["Тёмно-красный", "#7a1f1f"], ["Оранжевый", "#e67e22"], ["Жёлтый", "#f1c40f"], ["Зелёный", "#2e9e5b"],
	["Тёмно-зелёный", "#1f5a3a"], ["Голубой", "#3b9ae1"], ["Синий", "#1f4e9c"], ["Коричневый", "#6b4226"],
]

var _note: Label
var _controls: VBoxContainer
var _zone_opt: OptionButton
var _color_btn: ColorPickerButton
var _finish_row: HBoxContainer
var _finish_opt: OptionButton
var _cover_check: CheckBox
var _name_edit: LineEdit
var _saved_list: ItemList
var _status: Label
var _zones: Array[Dictionary] = []
var _saved: Array[ModelVariant] = []
var _silent := false   # идёт программное заполнение элементов, их обработчики молчат
var _mode := MODE_ZONES
var _mode_zones_btn: Button
var _mode_brush_btn: Button
var _mode_ins_btn: Button
var _ins_box: VBoxContainer            # панель режима «Надписи»
var _ins_plate_opt: OptionButton       # табличка (I8): пресет цветов
var _ins_frame_cm: SpinBox             # табличка: толщина рамки, см (в записи мм; не путать с _ins_frame: рамка выбранной надписи)
var _ins_nofill_cb: CheckBox           # табличка без фона: только рамка и текст
var _ins_pad: SpinBox                  # табличка: поля, см
var _ins_bg_btn: ColorPickerButton     # табличка: цвет фона
var _ins_frame_btn: ColorPickerButton  # табличка: цвет рамки
var _ins_text_btn: ColorPickerButton   # табличка: цвет текста
var _ins_radius: SpinBox               # табличка: радиус углов, см
var _row_host: VBoxContainer           # куда _option_row кладёт строки (панель кисти или панель надписей)
var _pick: ModelPick                   # луч в точку модели и опорный меш для надписей (без движка кисти)
var _pick_meshes: Array = []           # меши, по которым построен _pick
var _zone_cap: Label
var _zone_row: HBoxContainer
var _brush_box: VBoxContainer
var _brush_note: Label
var _tool := "brush"
var _tool_buttons := {}
var _tool_params := {}          # id инструмента -> {size, hardness, flow, ...}: правки ползунков помнятся по инструментам
var _size_slider: HSlider
var _flow_slider: HSlider
var _hard_slider: HSlider
var _undo_btn: Button
var _redo_btn: Button
var _scatter_slider: HSlider
var _spacing_slider: HSlider
var _cursor: PaintCursor          # контур кисти на модели (в World3D студии)
var _preview_engine: Object       # движок кисти или ModelPick, для которого запомнена точка предпросмотра
var _preview_pos := Vector3.ZERO  # последняя точка под курсором на модели (пространство опорного меша)
var _preview_normal := Vector3.UP
var _preview_ok := false
var _busy_box: CenterContainer    # панелька «Построение карты кисти, ждите» поверх вида
var _busy_label: Label
var _sample_random_cb: CheckBox
var _end_opt: OptionButton        # конец кисти: круг, щётка, губка, брызги, квадрат
var _end_row: Control
var _relief_kind_opt: OptionButton  # куда красит сухая кисть: кромки и выступы или впадины и тени
var _relief_kind_row: Control
var _decal_opt: OptionButton
var _decal_ids: Array[String] = []
var _decal_angle_slider: HSlider
var _decal_mirror_cb: CheckBox
var _accumulate_cb: CheckBox           # нарастание краски (аэрограф): штамп повторяется, пока кнопка удержана на месте
var _sample_rows: Array = []           # строки образца (у маски скрыты)
var _decal_label: Label
var _mask_kind_opt: OptionButton        # маска: скотч мазком или трафарет картинкой
var _mask_action_opt: OptionButton      # скотч: закрыть или открыть (снять)
var _stencil_cover_opt: OptionButton    # трафарет: что накрывает, рисунок или фон
var _mask_note: Label
var _mask_clear_btn: Button
var _decal_rows: Array = []            # строки картинки трафарета: список, поворот, зеркало (видны только у трафарета)
var _ins_action_btns: Array[Button] = []   # три кнопки в ряд: поставить, выбрать, переставить
var _ins_overlap_note := ""          # предупреждение о перекрытии с другими надписями после постановки
var _ins_text: TextEdit
var _ins_font_opt: OptionButton
var _ins_font_ids: Array[String] = []
var _ins_type_opt: OptionButton        # тип надписи: текст или картинка (ATTN_22 I3)
var _ins_pic_opt: OptionButton         # картинка из папки игры
var _ins_pic_ids: Array[String] = []
var _ins_width: SpinBox                # ширина картинки на модели, см
var _ins_cap: SpinBox
var _ins_mm: SpinBox
var _ins_angle: SpinBox
var _ins_stress_n: SpinBox
var _ins_stress_unique: CheckBox
var _ins_info: Label
var _ins_data := {}                    # картинка текста для курсора: tex, w, h, font_px, cap_m, key
var _ins_busy := false
var _ins_dirty := false
var _ins_silent := false               # идёт программное заполнение полей надписи
var _ins_sel := -1                     # выбранная запись: индекс в screen.variant.decals
var _ins_frame: Decal                  # рамка выбранной надписи
var _ins_stress_root: Node3D           # временные копии замера нагрузки (в исполнение не попадают)
var _sample_shift := Vector2.ZERO # сдвиг образца текущего мазка
var _relief_note: Label
var _relief_sens_slider: HSlider
var _relief_width_slider: HSlider
var _relief_want := 0.0           # какая ширина перехода нужна карте рельефа
var _relief_busy := false
var _sample_opt: OptionButton
var _sample_ids: Array[String] = []   # id образцов в списке по порядку (после «Без образца»)
var _sample_size_slider: HSlider
var _stroke_active := false
var _last_pos := Vector2.ZERO
var _carry_px := 0.0              # сколько пикселей пройдено после последнего штампа
var _travel_px := 0.0             # длина мазка в пикселях (запас краски сухой кисти)
var _stroke_prev := Vector3.ZERO  # предыдущая точка мазка на модели
var _stroke_prev_ok := false
var _stroke_tan := Vector3.ZERO   # последнее направление мазка в касательной плоскости
var _rng := RandomNumberGenerator.new()
var _synced_engine: PaintEngine   # движок и исполнение, с которыми слой кисти уже согласован (см. _enter_brush)
var _synced_variant: ModelVariant


func _init() -> void:
	id = &"paint"
	title = "Покраска"


func _ready() -> void:
	add_theme_constant_override("separation", 6)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(scroll)
	var card := VBoxContainer.new()
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.add_theme_constant_override("separation", 6)
	scroll.add_child(card)

	var head := Label.new()
	head.text = "Покраска"
	head.add_theme_font_size_override("font_size", 18)
	card.add_child(head)
	_note = Label.new()
	_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	card.add_child(_note)

	_controls = VBoxContainer.new()
	_controls.add_theme_constant_override("separation", 6)
	card.add_child(_controls)

	var mode_row := HBoxContainer.new()
	_controls.add_child(mode_row)
	var mode_group := ButtonGroup.new()
	_mode_zones_btn = Button.new()
	_mode_zones_btn.text = "Заливка зон"
	_mode_zones_btn.toggle_mode = true
	_mode_zones_btn.button_group = mode_group
	_mode_zones_btn.button_pressed = true
	_mode_zones_btn.pressed.connect(_set_mode.bind(MODE_ZONES))
	mode_row.add_child(_mode_zones_btn)
	_mode_brush_btn = Button.new()
	_mode_brush_btn.text = "Кисть"
	_mode_brush_btn.toggle_mode = true
	_mode_brush_btn.button_group = mode_group
	_mode_brush_btn.pressed.connect(_set_mode.bind(MODE_BRUSH))
	mode_row.add_child(_mode_brush_btn)
	_mode_ins_btn = Button.new()
	_mode_ins_btn.text = "Надписи"
	_mode_ins_btn.toggle_mode = true
	_mode_ins_btn.button_group = mode_group
	_mode_ins_btn.pressed.connect(_set_mode.bind(MODE_INSCRIPTIONS))
	mode_row.add_child(_mode_ins_btn)

	_zone_cap = _caption("Зона")
	_controls.add_child(_zone_cap)
	_zone_opt = OptionButton.new()
	_zone_opt.item_selected.connect(func(_i: int) -> void: _sync_controls())
	_controls.add_child(_zone_opt)

	_controls.add_child(_caption("Цвет"))
	_color_btn = ColorPickerButton.new()
	_color_btn.edit_alpha = false
	_color_btn.custom_minimum_size = Vector2(0, 28)
	_color_btn.color = Color.from_string(PALETTE[3][1], Color.RED)
	_color_btn.color_changed.connect(func(_c: Color) -> void: _apply_zone())
	_controls.add_child(_color_btn)
	var grid := GridContainer.new()
	grid.columns = 6
	for p in PALETTE:
		var b := Button.new()
		b.custom_minimum_size = Vector2(32, 28)
		b.tooltip_text = p[0]
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color.from_string(p[1], Color.WHITE)
		sb.set_corner_radius_all(3)
		for state in ["normal", "hover", "pressed", "focus"]:
			b.add_theme_stylebox_override(state, sb)
		b.pressed.connect(_pick_palette.bind(p[1]))
		grid.add_child(b)
	_controls.add_child(grid)

	_finish_row = HBoxContainer.new()
	_controls.add_child(_finish_row)
	_finish_opt = OptionButton.new()
	_finish_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for key in PaintData.FINISH_ORDER:
		_finish_opt.add_item(str(PaintData.FINISHES[key]["name"]))
		_finish_opt.set_item_metadata(_finish_opt.item_count - 1, key)
	_finish_opt.item_selected.connect(func(_i: int) -> void: _apply_zone(false))
	_finish_row.add_child(_finish_opt)
	_cover_check = CheckBox.new()
	_cover_check.text = "Кроющая"
	_cover_check.button_pressed = true
	_cover_check.tooltip_text = "Кроющая краска закрывает рисунок модели. Без галочки цвет накладывается на рисунок (лессировка)."
	_cover_check.toggled.connect(func(_on: bool) -> void: _apply_zone(false))
	_finish_row.add_child(_cover_check)

	var row := HBoxContainer.new()
	_zone_row = row
	_controls.add_child(row)
	var reset_zone := Button.new()
	reset_zone.text = "Сбросить зону"
	reset_zone.pressed.connect(_on_reset_zone)
	row.add_child(reset_zone)
	var reset_all := Button.new()
	reset_all.text = "Сбросить всё"
	reset_all.pressed.connect(_on_reset_all)
	row.add_child(reset_all)

	_build_brush_box()

	_controls.add_child(HSeparator.new())
	_controls.add_child(_caption("Исполнения"))
	_name_edit = LineEdit.new()
	_name_edit.placeholder_text = "Название исполнения"
	_controls.add_child(_name_edit)
	var row2 := HBoxContainer.new()
	_controls.add_child(row2)
	var save := Button.new()
	save.text = "Сохранить"
	save.pressed.connect(_on_save.bind(false))
	row2.add_child(save)
	var save_new := Button.new()
	save_new.text = "Как новое"
	save_new.pressed.connect(_on_save.bind(true))
	row2.add_child(save_new)
	_saved_list = ItemList.new()
	_saved_list.custom_minimum_size = Vector2(0, 110)
	_saved_list.item_activated.connect(func(_i: int) -> void: _on_load())
	_controls.add_child(_saved_list)
	var row3 := HBoxContainer.new()
	_controls.add_child(row3)
	var load_btn := Button.new()
	load_btn.text = "Загрузить"
	load_btn.pressed.connect(_on_load)
	row3.add_child(load_btn)
	var del_btn := Button.new()
	del_btn.text = "Удалить"
	del_btn.pressed.connect(_on_delete)
	row3.add_child(del_btn)

	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.modulate = Color(1, 1, 1, 0.6)
	add_child(_status)


func enter() -> void:
	_refresh()


func on_loading(_setting: EntitySetting) -> void:
	_status.text = ""


func on_subject(_setting: EntitySetting, _info: Dictionary, _ms: int) -> void:
	_refresh()


# ==========================================
# СОСТОЯНИЕ
# ==========================================

func _paint_level() -> int:
	return screen.rules.level(LibraryRules.K_PAINT)


func _refresh() -> void:
	var meshes: Array = screen.body_meshes()
	var level := _paint_level()
	var locked: bool = screen.is_current_locked()
	var usable := level > 0 and not locked and not meshes.is_empty()
	_controls.visible = usable
	if level == 0:
		_note.text = "Покраска отключена правилами (%s)." % screen.rules.label()
	elif locked:
		_note.text = "Модель закрыта: красить можно только открытые модели."
	elif meshes.is_empty():
		_note.text = "У модели нет мешей для покраски."
	else:
		_note.text = "Выберите зону и цвет: покраска применяется сразу. Несохранённые правки пропадут при выборе другой модели."
	if not usable:
		return
	# Новая модель: движок кисти освобождён экраном, режим «Кисть» сбрасывается на «Заливку зон»
	if _mode == MODE_BRUSH and (screen.paint_engine == null or not screen.paint_engine.is_built):
		_mode = MODE_ZONES
		_mode_zones_btn.button_pressed = true
	var can_brush := level >= 2 and not PaintEngine.candidates(meshes).is_empty()
	_mode_brush_btn.disabled = not can_brush
	if level < 2:
		_mode_brush_btn.tooltip_text = "Кисть доступна с уровня 2 (правила)"
	elif not can_brush:
		_mode_brush_btn.tooltip_text = "У модели нет мешей с UV2 (tests/uv2_audit.gd, tools/glb_preflight.py --brush): кисть недоступна, остаётся заливка зон"
	else:
		_mode_brush_btn.tooltip_text = "Рисовать кистью, аэрографом и ластиком по UV2 модели"
	# Надписи (I7a): узлы Decal по точке на модели, UV2 и карта кисти не нужны; доступны с того же уровня правил, что кисть
	_pick = null
	_mode_ins_btn.disabled = level < 2
	_mode_ins_btn.tooltip_text = "Надписи и картинки узлом Decal: клик по модели ставит, выбирает или переставляет. UV2 не нужна" if level >= 2 else "Надписи доступны с уровня 2 (правила)"
	if _mode == MODE_INSCRIPTIONS and level < 2:
		_mode = MODE_ZONES
		_mode_zones_btn.button_pressed = true
	_update_tool_levels(level)
	_apply_mode_visibility()
	_build_zone_list()
	_sync_controls()
	_refresh_saved()


func _build_zone_list() -> void:
	var keep := _selected_zone_id()
	var key: StringName = screen.current_setting.get_key() if screen.current_setting != null else &""
	_zones = PaintZones.list(screen.body_meshes(), ModelInfo.find(key))
	_silent = true
	_zone_opt.clear()
	var painted := PaintData.zones(screen.variant.paint)
	var select := 0
	for i in _zones.size():
		var z := _zones[i]
		var mark := "  ●" if painted.has(z["id"]) else ""
		_zone_opt.add_item(str(z["title"]) + mark)
		if z["id"] == keep:
			select = i
	_zone_opt.select(select)
	_silent = false


func _selected_zone_id() -> String:
	var i := _zone_opt.selected if _zone_opt != null else -1
	if i < 0 or i >= _zones.size():
		return PaintData.ALL
	return str(_zones[i]["id"])


## Элементы показывают состояние выбранной зоны из исполнения
func _sync_controls() -> void:
	if _silent:
		return
	_silent = true
	var spec := PaintData.zone_spec(screen.variant.paint, _selected_zone_id())
	if not spec.is_empty():
		_color_btn.color = Color.from_string(str(spec["color"]), _color_btn.color)
		_cover_check.button_pressed = bool(spec["cover"])
		var idx := PaintData.FINISH_ORDER.find(str(spec["finish"]))
		_finish_opt.select(maxi(idx, 0))
	_silent = false


## Записать в зону то, что выбрано в элементах, и применить. color_changed: создаёт зону.
## Отделка и «кроющая» меняют только уже окрашенную зону (чтобы не красить зону случайно)
func _apply_zone(create := true) -> void:
	if _silent or _mode != MODE_ZONES:
		return
	var zone := _selected_zone_id()
	if not create and PaintData.zone_spec(screen.variant.paint, zone).is_empty():
		return
	var finish := str(_finish_opt.get_item_metadata(_finish_opt.selected))
	if _paint_level() < 2:
		finish = "keep"
	var cover := _cover_check.button_pressed if _paint_level() >= 2 else true
	PaintData.set_zone(screen.variant.paint, zone, _color_btn.color, finish, cover)
	screen.apply_variant()
	_mark_painted()


func _pick_palette(hex: String) -> void:
	_color_btn.color = Color.from_string(hex, _color_btn.color)
	_apply_zone()


func _mark_painted() -> void:
	var painted := PaintData.zones(screen.variant.paint)
	for i in _zones.size():
		var z := _zones[i]
		_zone_opt.set_item_text(i, str(z["title"]) + ("  ●" if painted.has(z["id"]) else ""))


func _on_reset_zone() -> void:
	PaintData.clear_zone(screen.variant.paint, _selected_zone_id())
	screen.apply_variant()
	_mark_painted()


func _on_reset_all() -> void:
	PaintData.clear_all(screen.variant.paint)
	screen.apply_variant()
	_mark_painted()


# ==========================================
# ИСПОЛНЕНИЯ
# ==========================================

func _refresh_saved() -> void:
	_saved_list.clear()
	if screen.current_setting == null:
		return
	_saved = VariantIO.list_variants(VariantIO.DEFAULT_DIR, String(screen.current_setting.get_key()))
	for v in _saved:
		_saved_list.add_item(v.name if v.name != "" else v.id)


func _on_save(as_new: bool) -> void:
	var v: ModelVariant = screen.variant
	var old_id := v.id
	if as_new or not ModelVariant.is_valid_id(v.id):
		v.id = ModelVariant.make_id()
	var typed := _name_edit.text.strip_edges()
	if typed != "":
		v.name = typed
	elif v.name == "":
		v.name = "Исполнение %d" % (_saved.size() + 1)
	_name_edit.text = v.name

	# Слой кисти: живой слой движка, а без движка прежние файлы слоёв исполнения (при «Как новое» копируются)
	var files := {}
	var eng: PaintEngine = screen.paint_engine
	if eng != null and eng.is_built:
		await eng.wait_idle()
		PaintData.remove_texture_layer(v.paint, PaintData.TEXTURE_LAYER_ID)
		if not eng.is_empty():
			var file := PaintData.TEXTURE_LAYER_ID + ".png"
			files[file] = eng.to_png()
			PaintData.set_texture_layer(v.paint, PaintData.TEXTURE_LAYER_ID, str(eng.target.name), eng.res, file, PackedByteArray(), eng.mesh_names())
	else:
		for layer in PaintData.texture_layers(v.paint):
			var f := str(layer.get("file", ""))
			if f != "" and ModelVariant.is_valid_id(old_id):
				var bytes := VariantIO.load_layer_png(old_id, f)
				if not bytes.is_empty():
					files[f] = bytes
			elif f == "" and layer.get("data") is PackedByteArray and not (layer["data"] as PackedByteArray).is_empty():
				# слой пришёл байтами внутри исполнения (вагон из игры): сохраняем его файлом исполнения
				f = str(layer.get("id", PaintData.TEXTURE_LAYER_ID)) + ".png"
				files[f] = layer["data"]
				layer["file"] = f
	var err := VariantIO.save_layers(v.id, files)
	if err == OK:
		err = VariantIO.save_variant(v)
	if err != OK:
		_status.text = "Не удалось сохранить исполнение (код %d)." % err
		return
	if not screen.profile.variants.has(v.id):
		screen.profile.variants.append(v.id)
		VariantIO.save_profile(screen.profile)
	_status.text = "Сохранено: %s%s." % [v.name, " (со слоем кисти)" if not files.is_empty() else ""]
	_refresh_saved()


func _on_load() -> void:
	var sel := _saved_list.get_selected_items()
	if sel.is_empty() or sel[0] >= _saved.size():
		return
	var loaded := _saved[sel[0]].duplicate_variant()
	loaded.base = String(screen.current_setting.get_key())
	screen.variant = loaded
	_name_edit.text = loaded.name
	_build_zone_list()
	_sync_controls()
	await _sync_engine_from_variant()
	_status.text = "Загружено: %s." % loaded.name


## Слой кисти исполнения в Library: есть движок (режим «Кисть» уже включали) загружает в него PNG или очищает слой;
## движка нет: слой показывается статичной накладкой из файла, движок подхватит его при входе в «Кисть»
func _sync_engine_from_variant() -> void:
	var v: ModelVariant = screen.variant
	var layers := PaintData.texture_layers(v.paint)
	var eng: PaintEngine = screen.paint_engine
	if eng != null and eng.is_built:
		_synced_engine = eng
		_synced_variant = v
		var bytes := PackedByteArray()
		if not layers.is_empty():
			bytes = VariantIO.layer_bytes(layers[0], v.id)      # файл исполнения или байты внутри (вагон из игры, ATTN_22 I2)
		if bytes.is_empty():
			await eng.wait_idle()
			if not eng.is_empty():
				eng.clear()
		else:
			await eng.load_png(bytes)
		screen.apply_variant()
	else:
		screen.show_variant_layers()


func _on_delete() -> void:
	var sel := _saved_list.get_selected_items()
	if sel.is_empty() or sel[0] >= _saved.size():
		return
	var v := _saved[sel[0]]
	VariantIO.delete_variant(v.id)
	screen.profile.variants.erase(v.id)
	VariantIO.save_profile(screen.profile)
	_status.text = "Удалено: %s." % (v.name if v.name != "" else v.id)
	_refresh_saved()


func _caption(text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.modulate = Color(1, 1, 1, 0.7)
	return l


# ==========================================
# РЕЖИМ «КИСТЬ» (C2.1)
# ==========================================

func _build_brush_box() -> void:
	for id in PaintBrushes.ORDER:
		_tool_params[id] = PaintBrushes.preset(id)
	_brush_box = VBoxContainer.new()
	_brush_box.add_theme_constant_override("separation", 6)
	_brush_box.visible = false
	_controls.add_child(_brush_box)
	_row_host = _brush_box

	_brush_note = Label.new()
	_brush_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_brush_box.add_child(_brush_note)

	var tool_row := HFlowContainer.new()
	tool_row.add_theme_constant_override("h_separation", 4)
	tool_row.add_theme_constant_override("v_separation", 4)
	_brush_box.add_child(tool_row)
	var group := ButtonGroup.new()
	for id in PaintBrushes.ORDER:
		var b := Button.new()
		b.text = str(PaintBrushes.PRESETS[id]["name"])
		b.toggle_mode = true
		b.button_group = group
		b.button_pressed = id == _tool
		b.pressed.connect(_select_tool.bind(id))
		tool_row.add_child(b)
		_tool_buttons[id] = b
	_build_end_row()

	# минимумы в три раза меньше прежних (размер 1 -> 0.33, поток 5 -> 1.67); у жёсткости минимум 0 и так
	_size_slider = _add_slider("Размер, %", 0.33, 30.0, 0.01, "size")
	_flow_slider = _add_slider("Поток, %", 1.67, 100.0, 0.01, "flow")
	_accumulate_cb = CheckBox.new()
	_accumulate_cb.text = "Нарастание краски (аэрограф)"
	_accumulate_cb.tooltip_text = "Пока кнопка удержана на месте, краска продолжает ложиться и густеет. Аэрограф: жёсткость 0, поток около 12% и эта галка"
	_accumulate_cb.toggled.connect(func(on: bool) -> void:
		if not _silent:
			_tool_params[_tool]["accumulate"] = on)
	_brush_box.add_child(_accumulate_cb)
	_hard_slider = _add_slider("Жёсткость, %", 0.0, 95.0, 1.0, "hardness")
	_scatter_slider = _add_slider("Разброс, %", 0.0, 200.0, 1.0, "scatter")
	_spacing_slider = _add_slider("Шаг, px", 2.0, 60.0, 1.0, "spacing", 1.0)
	_build_sample_row()
	_sample_size_slider = _add_slider("Размер образца, %", 5.0, 100.0, 1.0, "sample_size")
	_relief_note = Label.new()
	_relief_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_relief_note.text = "Режим работает с текстурой модели: красит только по переходам яркости её базовой текстуры (светлые кромки, тёмные впадины). На модели без текстуры ничего не красит."
	_relief_note.add_theme_color_override("font_color", Color(1.0, 0.82, 0.4))
	_brush_box.add_child(_relief_note)
	_build_relief_kind_row()
	_relief_sens_slider = _add_slider("Чувств. рельефа, %", 20.0, 400.0, 5.0, "relief_sens")
	_relief_sens_slider.tooltip_text = "Сухая кисть и смывка красят только по рельефу: переходу яркости текстуры. Больше: красит и слабый контраст"
	_relief_width_slider = _add_slider("Ширина кромки, px", 1.0, 10.0, 1.0, "relief_width", 1.0)
	_relief_width_slider.tooltip_text = "Радиус перехода в пикселях слоя краски: чем больше, тем шире полоса вдоль кромки"
	_build_decal_rows()
	_build_mask_rows()
	_build_inscription_rows()
	_sample_rows = [_sample_opt.get_parent(), _sample_random_cb, _sample_size_slider.get_parent()]

	var row := HBoxContainer.new()
	_brush_box.add_child(row)
	_undo_btn = Button.new()
	_undo_btn.text = "Отменить"
	_undo_btn.tooltip_text = "Ctrl+Z"
	_undo_btn.pressed.connect(_on_undo)
	row.add_child(_undo_btn)
	_redo_btn = Button.new()
	_redo_btn.text = "Повторить"
	_redo_btn.tooltip_text = "Ctrl+Y"
	_redo_btn.pressed.connect(_on_redo)
	row.add_child(_redo_btn)
	var clear_btn := Button.new()
	clear_btn.text = "Очистить слой"
	clear_btn.pressed.connect(_on_clear_layer)
	row.add_child(clear_btn)
	_sync_tool_sliders()


## Конец кисти: один инструмент «Кисть» с разными концами, а не по кнопке на каждый конец. Форма, поворот, разброс и шаг
## берутся из PaintBrushes.TIPS (apply_tip); у кисти, аэрографа, ластика и сухой кисти
func _build_end_row() -> void:
	var row := HBoxContainer.new()
	_brush_box.add_child(row)
	_end_row = row
	var l := Label.new()
	l.text = "Конец кисти"
	l.custom_minimum_size = Vector2(100, 0)
	row.add_child(l)
	_end_opt = OptionButton.new()
	_end_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_end_opt.tooltip_text = "Форма штампа: круг, щётка (полосы), губка (пористое пятно), брызги (россыпь), квадрат. Размер при смене конца подстраивается, дальше его можно менять ползунком"
	for id in PaintBrushes.TIP_ORDER:
		_end_opt.add_item(str(PaintBrushes.TIPS[id]["name"]))
	_end_opt.item_selected.connect(func(i: int) -> void:
		if _silent or i >= PaintBrushes.TIP_ORDER.size():
			return
		PaintBrushes.apply_tip(_tool_params[_tool], PaintBrushes.TIP_ORDER[i], float(PaintBrushes.PRESETS[_tool]["size"]))
		_sync_tool_sliders())
	row.add_child(_end_opt)


## Вид сухой кисти: куда ложится краска. Видна только у инструментов с рельефом
func _build_relief_kind_row() -> void:
	var row := HBoxContainer.new()
	_brush_box.add_child(row)
	_relief_kind_row = row
	var l := Label.new()
	l.text = "Красит"
	l.custom_minimum_size = Vector2(100, 0)
	row.add_child(l)
	_relief_kind_opt = OptionButton.new()
	_relief_kind_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_relief_kind_opt.tooltip_text = "Кромки и выступы: светлые края и бугры рельефа текстуры. Впадины и тени: тёмные углубления (смывка)"
	for k in PaintBrushes.RELIEF_KINDS:
		_relief_kind_opt.add_item(str(k[1]))
	_relief_kind_opt.item_selected.connect(func(i: int) -> void:
		if not _silent and i < PaintBrushes.RELIEF_KINDS.size():
			_tool_params[_tool]["relief"] = float(PaintBrushes.RELIEF_KINDS[i][0]))
	row.add_child(_relief_kind_opt)


## Строка с выпадающим списком: подпись слева, список справа. Возвращает список (строка это его родитель)
func _option_row(caption: String, items: Array, tooltip: String) -> OptionButton:
	var row := HBoxContainer.new()
	_row_host.add_child(row)
	var l := Label.new()
	l.text = caption
	l.custom_minimum_size = Vector2(100, 0)
	row.add_child(l)
	var opt := OptionButton.new()
	opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	opt.tooltip_text = tooltip
	for it in items:
		opt.add_item(str(it))
	row.add_child(opt)
	return opt


## Инструмент «Маска»: скотч (мазком) и трафарет (картинкой) пишут в одну карту закрытых участков. Краска и ластик не
## действуют там, где закрыто. Закрытое показано красным; маска временная (в исполнение не сохраняется)
func _build_mask_rows() -> void:
	_mask_kind_opt = _option_row("Тип", ["Скотч (мазком)", "Трафарет (картинкой)"],
		"Скотч: закрывает участок мазком, как малярная лента. Трафарет: накрывает участок по картинке (звезда, цифра, своя картинка)")
	_mask_kind_opt.item_selected.connect(func(i: int) -> void:
		if not _silent:
			_tool_params[_tool]["mask_kind"] = "tape" if i == 0 else "stencil"
			_sync_tool_sliders())
	_mask_action_opt = _option_row("Действие", ["Закрыть краску", "Открыть (снять скотч)"],
		"Открыть: стирает маску под мазком. Вся маска: кнопка «Очистить маску»")
	_mask_action_opt.item_selected.connect(func(i: int) -> void:
		if not _silent:
			_tool_params[_tool]["mask_close"] = i == 0)
	_stencil_cover_opt = _option_row("Накрывает", ["Рисунок", "Фон"],
		"У трафарета два «цвета»: рисунок и фон. Какой накрывает, тот закрыт для краски, другой открыт. Если у картинки есть прозрачность, рисунок это непрозрачная часть, а прозрачная открыта; если картинка сплошная (два цвета), рисунок это её тёмная часть")
	_stencil_cover_opt.item_selected.connect(func(i: int) -> void:
		if not _silent:
			_tool_params[_tool]["stencil_cover"] = "ink" if i == 0 else "bg")
	_mask_note = Label.new()
	_mask_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_mask_note.text = "Закрытое маской показано красным: краска и ластик туда не действуют. Маска временная и в исполнение не сохраняется."
	_mask_note.add_theme_color_override("font_color", Color(1.0, 0.82, 0.4))
	_brush_box.add_child(_mask_note)
	_mask_clear_btn = Button.new()
	_mask_clear_btn.text = "Очистить маску"
	_mask_clear_btn.pressed.connect(func() -> void:
		if screen != null and screen.paint_engine != null:
			screen.paint_engine.clear_mask())
	_brush_box.add_child(_mask_clear_btn)


## Строки картинки трафарета: выбор картинки, поворот, зеркало. Видны только у трафарета (маска, вид «Трафарет»). Инструмента
## «Декаль» (штамп картинки в слой) с I7b нет: картинки на модель ставят надписи-картинки
func _build_decal_rows() -> void:
	var row := HBoxContainer.new()
	_brush_box.add_child(row)
	var l := Label.new()
	l.text = "Рисунок"
	l.custom_minimum_size = Vector2(100, 0)
	row.add_child(l)
	_decal_label = l
	_decal_opt = OptionButton.new()
	_decal_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_decal_opt.tooltip_text = "Картинка трафарета: закрывает краску по своей форме. Свои картинки: png, jpg, webp в папке data/library/paint_decals или файл decal_*.png в data/library/paint_samples (форма по альфа-каналу)"
	_decal_opt.item_selected.connect(func(i: int) -> void:
		if _silent or i >= _decal_ids.size():
			return
		_tool_params[_tool]["decal"] = _decal_ids[i]
		_sync_tool_sliders())
	row.add_child(_decal_opt)
	_decal_angle_slider = _add_slider("Поворот, °", 0.0, 359.0, 1.0, "decal_angle", 1.0)
	_decal_mirror_cb = CheckBox.new()
	_decal_mirror_cb.text = "Зеркально"
	_decal_mirror_cb.toggled.connect(func(on: bool) -> void:
		if not _silent:
			_tool_params[_tool]["decal_mirror"] = on)
	_brush_box.add_child(_decal_mirror_cb)
	_decal_rows = [row, _decal_angle_slider.get_parent(), _decal_mirror_cb]
	_fill_decal_options()


## Список декалей: встроенные и картинки из папок со своими декалями (перечитываются)
func _fill_decal_options() -> void:
	PaintDecals.refresh()
	_decal_ids = PaintDecals.ids()
	_decal_opt.clear()
	for id in _decal_ids:
		_decal_opt.add_item(PaintDecals.title(id))
	if _tool_params.has(_tool):
		_decal_opt.select(maxi(_decal_ids.find(str(_tool_params[_tool]["decal"])), 0))


## Надписи (D1-D3): текст строится в картинку и ставится узлом Decal, а не в слой краски. Данные надписей лежат в буфере
## исполнения (screen.variant.decals, InscriptionData), узлы строит InscriptionApplier при каждом screen.apply_variant(), поэтому
## надписи сохраняются вместе с исполнением и работают в игре так же, как здесь. Резкость не зависит от слоя и UV2
func _build_inscription_rows() -> void:
	_ins_box = VBoxContainer.new()
	_ins_box.add_theme_constant_override("separation", 6)
	_ins_box.visible = false
	_controls.add_child(_ins_box)
	_row_host = _ins_box
	var ins_note := Label.new()
	ins_note.text = "Надписи и картинки узлом Decal (не слой краски, UV2 не нужна). Клик по модели работает с надписями. Сохраняются в исполнении (до %d). Ctrl+Z убирает последнюю, Delete выбранную" % InscriptionData.MAX_PER_VARIANT
	ins_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_ins_box.add_child(ins_note)
	var action_row := HBoxContainer.new()
	var action_group := ButtonGroup.new()
	var action_titles := ["Поставить", "Выбрать", "Переставить"]
	var action_tips := ["Клик ставит надпись", "Клик по надписи выбирает её (рамка), поля показывают её параметры", "Клик переносит выбранную надпись в новое место"]
	for ai in 3:
		var ab := Button.new()
		ab.text = action_titles[ai]
		ab.tooltip_text = action_tips[ai]
		ab.toggle_mode = true
		ab.button_group = action_group
		ab.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		ab.pressed.connect(_ins_update_info)
		action_row.add_child(ab)
		_ins_action_btns.append(ab)
	_ins_action_btns[0].button_pressed = true
	_ins_box.add_child(action_row)
	_ins_type_opt = _option_row("Тип", ["Текст", "Картинка"], "Текст строится в картинку; картинка берётся из списка декалей (встроенные формы и файлы папки игры data/library/paint_decals)")
	_ins_type_opt.item_selected.connect(func(_i: int) -> void:
		_ins_apply_type_rows()
		if not _ins_silent:
			_ins_rebuild())
	_ins_text = TextEdit.new()
	_ins_text.text = "ЕСТ 12345"
	_ins_text.placeholder_text = "Текст надписи (строки через Enter)"
	_ins_text.tooltip_text = "Картинка надписи строится при выходе из поля или кнопкой «Применить к выбранной»"
	_ins_text.custom_minimum_size = Vector2(0, 64)
	_ins_text.focus_exited.connect(func() -> void:
		if not _ins_silent:
			_ins_rebuild())
	_ins_box.add_child(_ins_text)
	_ins_font_opt = _option_row("Шрифт", ["Стандартный"], "Встроенные и файлы ttf, otf, woff2 из папки data/library/paint_fonts (или user://library/paint_fonts)")
	_ins_font_opt.item_selected.connect(func(_i: int) -> void:
		if not _ins_silent:
			_ins_rebuild())
	_fill_ins_fonts()
	_ins_cap = _ins_spin_row("Высота букв", InscriptionData.CAP_MIN_CM, InscriptionData.CAP_MAX_CM, 1.0, InscriptionData.DEFAULT_CAP_CM, " см", "Высота заглавной буквы на модели")
	_ins_mm = _ins_spin_row("Чёткость", InscriptionData.MM_MIN, InscriptionData.MM_MAX, 0.1, InscriptionData.DEFAULT_MM, " мм/px", "Сколько миллиметров на модели приходится на пиксель картинки надписи. Меньше: чётче и тяжелее по памяти (картинка не больше 2048 px в ширину). Кегль не ниже 16 px, поэтому у мелких надписей при чёткости 8–10 мм картинка и так крошечная")
	_ins_plate_opt = _option_row("Табличка", InscriptionData.PLATE_PRESET_TITLES, "Текст на плашке с рамкой и скруглением: всё рисуется в одну картинку (один узел Decal, 0 треугольников). Готовые наборы: белая с чёрным текстом и чёрная с белым; «Свои цвета»: фон, рамка и текст выбираются ниже (любой выбор цвета сам переключает на «Свои цвета»). Цвет палитры при табличке не используется. «Нет»: просто текст цветом палитры. Ставить на плоский участок борта")
	_ins_plate_opt.item_selected.connect(func(i: int) -> void:
		_ins_plate_preset_colors(i)
		_ins_apply_type_rows()
		if not _ins_silent:
			_ins_rebuild())
	_ins_bg_btn = _ins_color_row("Цвет фона", Color.WHITE, "Цвет плашки таблички")
	_ins_nofill_cb = CheckBox.new()
	_ins_nofill_cb.text = "Без фона (только рамка и текст)"
	_ins_nofill_cb.tooltip_text = "Внутри рамки прозрачно: видна поверхность модели. Цвет фона не используется"
	_ins_nofill_cb.toggled.connect(func(on: bool) -> void:
		_ins_bg_btn.disabled = on
		_ins_plate_sync_option()
		if not _ins_silent:
			_ins_rebuild())
	var nofill_row := HBoxContainer.new()
	nofill_row.add_child(_ins_nofill_cb)
	_ins_box.add_child(nofill_row)
	_ins_frame_btn = _ins_color_row("Цвет рамки", Color.BLACK, "Цвет рамки таблички (если рамка 0 мм, не виден)")
	_ins_text_btn = _ins_color_row("Цвет текста", Color.BLACK, "Цвет текста на табличке (не цвет палитры)")
	for cb in [_ins_bg_btn, _ins_frame_btn, _ins_text_btn]:
		(cb as ColorPickerButton).color_changed.connect(func(_c: Color) -> void:
			_ins_plate_sync_option())
		(cb as ColorPickerButton).popup_closed.connect(func() -> void:
			if not _ins_silent:
				_ins_rebuild())
	_ins_frame_cm = _ins_spin_row("Рамка", 0.0, InscriptionData.FRAME_MM_MAX / 10.0, 0.1, InscriptionData.DEFAULT_FRAME_MM / 10.0, " см", "Толщина рамки таблички; 0: без рамки")
	_ins_pad = _ins_spin_row("Поля", 0.0, InscriptionData.PAD_CM_MAX, 0.5, InscriptionData.DEFAULT_PAD_CM, " см", "Расстояние от текста до рамки таблички")
	_ins_radius = _ins_spin_row("Скругление", 0.0, InscriptionData.RADIUS_CM_MAX, 0.5, InscriptionData.DEFAULT_RADIUS_CM, " см", "Радиус углов таблички")
	_ins_pic_opt = _option_row("Картинка", [""], "Встроенные формы, картинки из папки игры data/library/paint_decals и из папки пользователя user://library/paint_decals. Файл пользователя при постановке вкладывается в исполнение (до %d КБ и %d px, не больше %d картинок на исполнение): он доедет до игры и другого ПК" % [int(PictureStore.MAX_BYTES / 1024.0), PictureStore.MAX_PX, PictureStore.MAX_PICTURES])
	_ins_pic_opt.item_selected.connect(func(_i: int) -> void:
		if not _ins_silent:
			_ins_rebuild())
	_ins_width = _ins_spin_row("Ширина", InscriptionData.WIDTH_MIN_CM, InscriptionData.WIDTH_MAX_CM, 1.0, InscriptionData.DEFAULT_WIDTH_CM, " см", "Ширина картинки на модели; высота по пропорциям картинки. Цвет палитры тонирует картинку (белый оставляет как есть)")
	_ins_width.value_changed.connect(func(_v: float) -> void:
		if not _ins_silent:
			_ins_rebuild())
	_fill_ins_pictures()
	_ins_angle = _ins_spin_row("Поворот", 0.0, 359.0, 1.0, 0.0, " °", "")
	_ins_apply_type_rows()
	for sb in [_ins_cap, _ins_mm, _ins_frame_cm, _ins_pad, _ins_radius]:
		(sb as SpinBox).value_changed.connect(func(_v: float) -> void:
			if not _ins_silent:
				_ins_rebuild())
	var row := HBoxContainer.new()
	_ins_box.add_child(row)
	var apply_btn := Button.new()
	apply_btn.text = "Применить к выбранной"
	apply_btn.tooltip_text = "Текст, шрифт, высота, чёткость, табличка (цвета, рамка, поля, скругление), поворот из полей и цвет из палитры (без таблички) записываются в выбранную надпись"
	apply_btn.pressed.connect(_ins_apply_selected)
	row.add_child(apply_btn)
	var del_btn := Button.new()
	del_btn.text = "Убрать выбранную"
	del_btn.pressed.connect(_ins_remove_selected)
	row.add_child(del_btn)
	row = HBoxContainer.new()
	_ins_box.add_child(row)
	var last_btn := Button.new()
	last_btn.text = "Убрать последнюю"
	last_btn.pressed.connect(_ins_remove_last)
	row.add_child(last_btn)
	var all_btn := Button.new()
	all_btn.text = "Убрать все"
	all_btn.pressed.connect(_ins_clear)
	row.add_child(all_btn)
	row = HBoxContainer.new()
	_ins_box.add_child(row)
	_ins_stress_n = SpinBox.new()
	_ins_stress_n.min_value = 1.0
	_ins_stress_n.max_value = 500.0
	_ins_stress_n.step = 1.0
	_ins_stress_n.value = 20.0
	_ins_stress_n.suffix = " шт"
	row.add_child(_ins_stress_n)
	_ins_stress_unique = CheckBox.new()
	_ins_stress_unique.text = "Разные картинки"
	_ins_stress_unique.tooltip_text = "Каждая копия со своим номером в тексте: показывает цену отдельных текстур (общий атлас декалей); построение занимает несколько секунд"
	row.add_child(_ins_stress_unique)
	var stress_btn := Button.new()
	stress_btn.text = "Замер нагрузки"
	stress_btn.tooltip_text = "Ставит временные копии текущей надписи по виду (в исполнение не попадают) и сравнивает кадр, GPU, CPU, draw call и видеопамять до и после. «Убрать все» снимает копии"
	stress_btn.pressed.connect(_ins_stress)
	row.add_child(stress_btn)
	_ins_info = Label.new()
	_ins_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_ins_info.add_theme_color_override("font_color", Color(0.7, 0.8, 0.9))
	_ins_box.add_child(_ins_info)
	_row_host = _brush_box        # дальше строки кисти


## Строка выбора цвета (без прозрачности: плашка непрозрачная)
func _ins_color_row(caption: String, value: Color, tip: String) -> ColorPickerButton:
	var row := HBoxContainer.new()
	var l := Label.new()
	l.text = caption
	l.custom_minimum_size = Vector2(100, 0)
	row.add_child(l)
	var cb := ColorPickerButton.new()
	cb.color = value
	cb.edit_alpha = false
	cb.custom_minimum_size = Vector2(0, 26)
	cb.tooltip_text = tip
	cb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(cb)
	_ins_box.add_child(row)
	return cb


## Готовый набор подставляет три цвета в поля (тихо, без перерисовки: её делает вызывающий); «Свои цвета» и «Нет» поля не трогают
func _ins_plate_preset_colors(index: int) -> void:
	if index < 0 or index >= InscriptionData.PLATE_PRESET_IDS.size():
		return
	var id := str(InscriptionData.PLATE_PRESET_IDS[index])
	if not InscriptionData.PLATE_PRESETS.has(id):
		return
	var pr: Dictionary = InscriptionData.PLATE_PRESETS[id]
	var was_silent := _ins_silent
	_ins_silent = true            # программная смена цвета не должна переключать список на «Свои цвета»
	_ins_nofill_cb.button_pressed = false
	_ins_bg_btn.disabled = false
	_ins_bg_btn.color = Color.from_string(str(pr["bg"]), Color.WHITE)
	_ins_frame_btn.color = Color.from_string(str(pr["frame"]), Color.BLACK)
	_ins_text_btn.color = Color.from_string(str(pr["text"]), Color.BLACK)
	_ins_silent = was_silent


## Цвета в полях изменены вручную: список показывает готовый набор, если цвета ему равны, иначе «Свои цвета»
func _ins_plate_sync_option() -> void:
	if _ins_plate_opt == null or _ins_plate_opt.selected <= 0 or _ins_silent:
		return
	var id := "custom" if _ins_nofill_cb.button_pressed else InscriptionData.preset_for_colors(_ins_bg_btn.color, _ins_frame_btn.color, _ins_text_btn.color)
	_ins_plate_opt.select(maxi(InscriptionData.PLATE_PRESET_IDS.find(id), 1))


func _ins_spin_row(caption: String, lo: float, hi: float, step: float, value: float, suffix: String, tip: String) -> SpinBox:
	var row := HBoxContainer.new()
	var l := Label.new()
	l.text = caption
	l.custom_minimum_size = Vector2(100, 0)
	row.add_child(l)
	var sb := SpinBox.new()
	sb.min_value = lo
	sb.max_value = hi
	sb.step = step
	sb.value = value
	sb.suffix = suffix
	sb.tooltip_text = tip
	sb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(sb)
	_ins_box.add_child(row)
	return sb


## Список шрифтов (встроенные и файлы из папок); выбранный по id сохраняется
func _fill_ins_fonts() -> void:
	if _ins_font_opt == null:
		return
	var keep := _ins_font_ids[_ins_font_opt.selected] if _ins_font_opt.selected >= 0 and _ins_font_opt.selected < _ins_font_ids.size() else ""
	_ins_font_ids = PaintInscriptions.font_ids()
	_ins_font_opt.clear()
	for id in _ins_font_ids:
		_ins_font_opt.add_item(PaintInscriptions.font_title(id))
	_ins_font_opt.select(maxi(_ins_font_ids.find(keep), 0))
	_fill_ins_pictures()


## Картинки игрока, вложенные в текущее исполнение (хэш -> байты)
func _ins_pictures() -> Dictionary:
	if screen != null and screen.variant != null:
		return screen.variant.pictures
	return {}


## Список картинок для надписей: встроенные формы, файлы папки игры (res://) и пользователя (user://, вкладываются в исполнение при постановке),
## затем уже вложенные в это исполнение (их можно ставить снова без нового файла)
func _fill_ins_pictures() -> void:
	if _ins_pic_opt == null:
		return
	var keep := _ins_pic_ids[_ins_pic_opt.selected] if _ins_pic_opt.selected >= 0 and _ins_pic_opt.selected < _ins_pic_ids.size() else ""
	_ins_pic_ids.clear()
	_ins_pic_opt.clear()
	for id in PaintDecals.ids():
		if InscriptionApplier.picture_allowed(id):
			_ins_pic_ids.append(id)
			_ins_pic_opt.add_item(PaintDecals.title(id) + (" (файл пользователя)" if InscriptionApplier.picture_is_user_file(id) else ""))
	var embedded := _ins_pictures().keys()
	embedded.sort()
	for k in embedded.size():
		_ins_pic_ids.append(PictureStore.id_of(str(embedded[k])))
		_ins_pic_opt.add_item("Вложенная №%d (%s)" % [k + 1, str(embedded[k]).substr(0, 6)])
	_ins_pic_opt.select(maxi(_ins_pic_ids.find(keep), 0))


## Тип надписи: 0 текст, 1 картинка
func _ins_type() -> int:
	return _ins_type_opt.selected if _ins_type_opt != null else 0


## Показывает поля выбранного типа: у текста текст, шрифт, высота букв, чёткость; у картинки картинка и ширина
func _ins_apply_type_rows() -> void:
	if _ins_type_opt == null or _ins_width == null or _ins_cap == null or _ins_plate_opt == null or _ins_text_btn == null or _ins_nofill_cb == null:
		return
	var image := _ins_type() == 1
	for c in [_ins_text, _ins_font_opt.get_parent(), _ins_cap.get_parent(), _ins_mm.get_parent(), _ins_plate_opt.get_parent()]:
		(c as Control).visible = not image
	var plated := not image and _ins_plate_opt.selected > 0
	for c in [_ins_frame_cm.get_parent(), _ins_nofill_cb.get_parent(), _ins_pad.get_parent(), _ins_radius.get_parent(), _ins_bg_btn.get_parent(), _ins_frame_btn.get_parent(), _ins_text_btn.get_parent()]:
		(c as Control).visible = plated
	for c in [_ins_pic_opt.get_parent(), _ins_width.get_parent()]:
		(c as Control).visible = image


func _ins_active() -> bool:
	return _mode == MODE_INSCRIPTIONS


## Луч и опорный меш для надписей: ModelPick по мешам показанной модели (без движка кисти и без UV2). Пересоздаётся, когда меши
## модели сменились. null, если у модели нет мешей с треугольниками
func _ins_pick() -> ModelPick:
	if screen == null:
		return null
	var meshes: Array = screen.body_meshes()
	if _pick == null or meshes != _pick_meshes:
		_pick = ModelPick.make(meshes)
		_pick_meshes = meshes.duplicate()
	return _pick if _pick.is_built else null


## Действие по клику: 0 поставить, 1 выбрать, 2 переставить выбранную
func _ins_action() -> int:
	for i in _ins_action_btns.size():
		if _ins_action_btns[i].button_pressed:
			return i
	return 0


## Записи надписей исполнения (буфер текущей модели)
func _ins_records() -> Array:
	return screen.variant.decals


## Записи изменены: применить исполнение (узлы надписей строит InscriptionApplier) и обновить строку состояния
func _ins_commit() -> void:
	PictureStore.prune(screen.variant.pictures, screen.variant.decals)     # картинки без надписей из исполнения уходят
	_fill_ins_pictures()
	screen.apply_variant()
	_ins_update_info()


## Параметры надписи из полей
func _ins_params() -> Dictionary:
	var font_id := _ins_font_ids[_ins_font_opt.selected] if _ins_font_opt.selected >= 0 and _ins_font_opt.selected < _ins_font_ids.size() else ""
	var pic_id := _ins_pic_ids[_ins_pic_opt.selected] if _ins_pic_opt.selected >= 0 and _ins_pic_opt.selected < _ins_pic_ids.size() else ""
	var plate := {}
	if _ins_type() == 0 and _ins_text_btn != null and _ins_plate_opt != null and _ins_plate_opt.selected > 0:
		plate = InscriptionData.sanitize_plate({"bg": "" if _ins_nofill_cb.button_pressed else "#" + _ins_bg_btn.color.to_html(false), "frame": "#" + _ins_frame_btn.color.to_html(false),
			"frame_mm": _ins_frame_cm.value * 10.0, "pad_cm": _ins_pad.value, "radius_cm": _ins_radius.value})
	# табличка: цвет текста из поля (цвета внутри картинки), без таблички цвет палитры
	var text_color: Color = _ins_text_btn.color if not plate.is_empty() else _color_btn.color
	return {"type": _ins_type(), "text": _ins_text.text.strip_edges(), "font": font_id, "cap_m": _ins_cap.value / 100.0, "mm": _ins_mm.value, "angle": _ins_angle.value,
		"decal": pic_id, "width_cm": _ins_width.value, "plate": plate, "text_color": text_color}


## Ключ картинки: что меняет её пиксели (поворот в него не входит)
func _ins_key(p: Dictionary) -> String:
	if int(p["type"]) == 1:
		return "%s|%.2f" % [InscriptionData.picture_key(str(p["decal"])), float(p["width_cm"])]
	return InscriptionData.key_of(str(p["text"]), str(p["font"]), snappedf(float(p["cap_m"]), 0.0001), snappedf(float(p["mm"]), 0.01), p["plate"], p["text_color"])


## Картинка надписи для курсора под текущие поля (через общий кэш: та же текстура потом идёт в узел надписи). Параллельные вызовы сводятся к одному циклу
func _ins_rebuild() -> void:
	if _ins_type() == 1:
		_ins_picture_data()
		return
	if _ins_busy:
		_ins_dirty = true
		return
	_ins_busy = true
	while true:
		_ins_dirty = false
		var p := _ins_params()
		if str(p["text"]).is_empty():
			break
		var key := _ins_key(p)
		if not _ins_data.is_empty() and str(_ins_data["key"]) == key:
			break
		var d: Dictionary = await InscriptionApplier.image_for(self, str(p["text"]), str(p["font"]), snappedf(float(p["cap_m"]), 0.0001), snappedf(float(p["mm"]), 0.01), p["plate"], p["text_color"])
		if d.is_empty():
			_ins_info.text = "Не удалось построить картинку надписи."
			break
		_ins_data = d
		_ins_update_info()
		if not _ins_dirty and _ins_key(_ins_params()) == key:
			break
	_ins_busy = false


## Данные картинки-декали для курсора и размещения (без построения: текстура уже есть в PaintDecals)
func _ins_picture_data() -> void:
	var p := _ins_params()
	var d := InscriptionApplier.picture_for(str(p["decal"]), _ins_pictures(), true)
	if d.is_empty():
		_ins_data = {}
		_ins_info.text = "Нет картинки: выберите из списка (папки игры и пользователя data/library/paint_decals, user://library/paint_decals)."
		return
	d["width_m"] = float(p["width_cm"]) / 100.0
	d["key"] = _ins_key(p)
	_ins_data = d
	_ins_update_info()


## Размер картинки надписи в единицах модели (дочерний узел меша масштабируется вместе с ним)
func _ins_size(d: Dictionary) -> Vector2:
	if d.has("width_m"):      # картинка-декаль: ширина задана, высота по пропорциям
		var wm := float(d["width_m"])
		return Vector2(wm, wm * float(d["h"]) / maxf(float(d["w"]), 1.0))
	return PaintInscriptions.world_size(int(d["w"]), int(d["h"]), int(d["font_px"]), float(d["cap_m"]), 1.0)


## Сколько узлов Decal сейчас в сцене студии (надписи, рамка выбора, контур кисти): они делят лимит кластерных элементов со светом
func _ins_decals_in_scene() -> int:
	var n := 0
	for d in screen.world.find_children("*", "Decal", true, false):
		if (d as Decal).is_visible_in_tree():
			n += 1
	return n


func _ins_update_info() -> void:
	if _ins_info == null:
		return
	var lines: Array[String] = []
	var head := "Надписей: %d из %d" % [_ins_records().size(), InscriptionData.MAX_PER_VARIANT]
	if _ins_sel >= 0 and _ins_sel < _ins_records().size():
		head += ", выбрана №%d" % (_ins_sel + 1)
	lines.append(head + ".")
	if not _ins_data.is_empty():
		if _ins_data.has("font_px"):
			var mm := PaintInscriptions.meters_per_px(float(_ins_data["cap_m"]), int(_ins_data["font_px"])) * 1000.0
			lines.append("Картинка %dx%d px, шрифт %d px, пиксель надписи около %.1f мм." % [int(_ins_data["w"]), int(_ins_data["h"]), int(_ins_data["font_px"]), mm])
		else:
			lines.append("Картинка-декаль %dx%d px, ширина на модели %.0f см." % [int(_ins_data["w"]), int(_ins_data["h"]), float(_ins_data["width_m"]) * 100.0])
	var keys := {}
	var mem := 0.0
	for rec in InscriptionData.sanitize(_ins_records()):
		var key := InscriptionData.key(rec)
		if keys.has(key):
			continue
		keys[key] = true
		var pic := InscriptionApplier.picture_for(str(rec["decal"]), _ins_pictures()) if InscriptionData.is_image(rec) else InscriptionApplier.cached(key)
		if not pic.is_empty():
			mem += _ins_mem_mb(int(pic["w"]), int(pic["h"]))
	if not keys.is_empty():
		lines.append("Разных картинок в исполнении: %d, память около %.1f МБ (с копией в атласе декалей)." % [keys.size(), mem])
	if _ins_type() == 0 and _ins_plate_opt != null and _ins_plate_opt.selected > 0 and not _ins_nofill_cb.button_pressed and not InscriptionData.legible(_ins_bg_btn.color, _ins_text_btn.color):
		lines.append("Цвет текста почти совпадает с цветом фона: надпись на табличке будет плохо читаться.")
	if _ins_overlap_note != "":
		lines.append(_ins_overlap_note)
	if not _ins_pictures().is_empty():
		lines.append(PictureStore.summary(_ins_pictures()))
	if _ins_type() == 1 and InscriptionApplier.picture_is_user_file(str(_ins_params()["decal"])):
		lines.append("Файл пользователя при постановке вложится в исполнение (уменьшится до %d px и %d КБ, если больше)." % [PictureStore.MAX_PX, int(PictureStore.MAX_BYTES / 1024.0)])
	if screen != null and screen.world != null:
		lines.append("Декалей в сцене: %d из лимита %d (общий со светом); бюджет надписей качества %d." % [_ins_decals_in_scene(), PaintInscriptions.cluster_limit(), InscriptionApplier.budget()])
	_ins_info.text = "\n".join(lines)


## Клик по модели в режиме надписи
func _ins_click(pos: Vector2) -> void:
	var eng: ModelPick = _ins_pick()
	if eng == null or not eng.is_built:
		return
	_ins_overlap_note = ""
	match _ins_action():
		1:
			var hit := eng.raycast(screen.world.camera, pos)
			var xf := eng.target.global_transform
			_ins_sel = InscriptionApplier.pick(eng.target, xf * (hit["position"] as Vector3)) if not hit.is_empty() else -1
			if _ins_sel >= 0:
				_ins_load_fields(_ins_sel)
			_ins_update_info()
		2:
			_ins_move_selected(pos)
		_:
			if _ins_data.is_empty() or str(_ins_data["key"]) != _ins_key(_ins_params()):
				await _ins_rebuild()
				if _ins_data.is_empty() or str(_ins_data["key"]) != _ins_key(_ins_params()):
					return
			_ins_place_at(pos)


## Идентификатор картинки для записи: файл пользователя вкладывается в исполнение (PictureStore) и даёт "h:<хэш>", остальные идентификаторы
## как есть. Пустая строка и причина в строке состояния, если вложить не удалось (файл не читается, не уложился в пределы)
func _ins_resolve_picture(id: String) -> String:
	if not InscriptionApplier.picture_is_user_file(id):
		return id
	var bytes := PictureStore.from_file(PaintDecals.file_path(id))
	if bytes.is_empty():
		_ins_info.text = "Картинку не удалось вложить: файл не читается или не помещается в %d КБ даже после уменьшения." % int(PictureStore.MAX_BYTES / 1024.0)
		return ""
	var r := PictureStore.add(screen.variant.pictures, bytes)
	if not bool(r["ok"]):
		_ins_info.text = str(r["reason"])
		return ""
	return str(r["id"])


## Новая запись надписи в точке экрана по текущим полям. Возвращает, добавлена ли
func _ins_place_at(pos: Vector2) -> bool:
	var eng: ModelPick = _ins_pick()
	if eng == null or not eng.is_built or _ins_data.is_empty():
		return false
	if _ins_records().size() >= InscriptionData.MAX_PER_VARIANT:
		_ins_info.text = "Лимит надписей исполнения: %d. Уберите ненужные." % InscriptionData.MAX_PER_VARIANT
		return false
	var hit := eng.raycast(screen.world.camera, pos)
	if hit.is_empty():
		return false
	var p := _ins_params()
	var rec: Dictionary
	if int(p["type"]) == 1:
		var pid := _ins_resolve_picture(str(p["decal"]))
		if pid.is_empty():
			return false
		rec = InscriptionData.make_image(pid, float(p["width_cm"]), float(p["angle"]), _color_btn.color, str(eng.target.name), hit["position"], hit["normal"])
	else:
		rec = InscriptionData.make(str(p["text"]), str(p["font"]), float(p["cap_m"]) * 100.0, float(p["mm"]), float(p["angle"]), p["text_color"],
			str(eng.target.name), hit["position"], hit["normal"], p["plate"])
	if rec.is_empty():
		PictureStore.prune(screen.variant.pictures, screen.variant.decals)
		return false
	# Порядок наложения перекрывающихся декалей в рендерере не задаётся (зависит от обхода сцены и камеры): предупреждаем о перекрытии
	var covered := _ins_count_overlaps(eng.target, eng.target.to_global(hit["position"] as Vector3), _ins_size(_ins_data))
	if covered > 0:
		_ins_overlap_note = "Новая надпись перекрывает %d других. Порядок наложения перекрывающихся надписей не гарантируется (может меняться от положения камеры): разнесите их или делайте текст на плашке одной табличкой." % covered
	_ins_records().append(rec)
	_ins_commit()
	return true


## Сколько уже построенных надписей на меше перекрывает прямоугольник size (метры, ширина и высота) с центром в точке мира center
## (грубо: по осям каждой декали, без учёта поворота новой надписи)
func _ins_count_overlaps(mesh: MeshInstance3D, center: Vector3, size: Vector2) -> int:
	var n := 0
	for d in InscriptionApplier.decals_of(mesh):
		var dec := d as Decal
		if dec == null or not is_instance_valid(dec):
			continue
		var local := dec.to_local(center)
		if absf(local.x) < (dec.size.x + size.x) * 0.5 and absf(local.z) < (dec.size.z + size.y) * 0.5 and absf(local.y) < maxf(dec.size.y, 0.05):
			n += 1
	return n


## Поля показывают параметры выбранной записи (картинку для курсора берём из общего кэша)
func _ins_load_fields(i: int) -> void:
	_fill_ins_pictures()      # вложенные картинки исполнения могли смениться (другое исполнение)
	var recs := InscriptionData.sanitize_indexed(_ins_records())
	var rec: Dictionary = {}
	for it in recs:
		if int(it["i"]) == i:
			rec = it["rec"]
	if rec.is_empty():
		return
	_ins_silent = true
	if InscriptionData.is_image(rec):
		_ins_type_opt.select(1)
		_ins_pic_opt.select(maxi(_ins_pic_ids.find(str(rec["decal"])), 0))
		_ins_width.value = float(rec["width_cm"])
	else:
		_ins_type_opt.select(0)
		_ins_text.text = str(rec["text"])
		_ins_font_opt.select(maxi(_ins_font_ids.find(str(rec["font"])), 0))
		_ins_cap.value = float(rec["cap_cm"])
		_ins_mm.value = float(rec["mm"])
		var plate := InscriptionData.plate_of(rec)
		if plate.is_empty():
			_ins_plate_opt.select(0)
		else:
			var fill := InscriptionData.plate_has_fill(plate)
			_ins_nofill_cb.button_pressed = not fill
			_ins_bg_btn.disabled = not fill
			if fill:
				_ins_bg_btn.color = Color.from_string(str(plate["bg"]), Color.WHITE)
			_ins_frame_btn.color = Color.from_string(str(plate["frame"]), Color.BLACK)
			_ins_text_btn.color = InscriptionData.color_of(rec)
			_ins_plate_opt.select(1 if not fill else maxi(InscriptionData.PLATE_PRESET_IDS.find(InscriptionData.preset_for_colors(_ins_bg_btn.color, _ins_frame_btn.color, _ins_text_btn.color)), 1))
		_ins_frame_cm.value = float(plate.get("frame_mm", InscriptionData.DEFAULT_FRAME_MM)) / 10.0
		_ins_pad.value = float(plate.get("pad_cm", InscriptionData.DEFAULT_PAD_CM))
		_ins_radius.value = float(plate.get("radius_cm", InscriptionData.DEFAULT_RADIUS_CM))
	_ins_angle.value = float(rec["angle"])
	_ins_apply_type_rows()
	_ins_silent = false
	_ins_rebuild()


## Перенос выбранной надписи в точку экрана (параметры и поворот прежние)
func _ins_move_selected(pos: Vector2) -> void:
	var eng: ModelPick = _ins_pick()
	if _ins_sel < 0 or _ins_sel >= _ins_records().size() or eng == null or not eng.is_built:
		return
	var hit := eng.raycast(screen.world.camera, pos)
	if hit.is_empty():
		return
	var rec := InscriptionData.sanitize_one(_ins_records()[_ins_sel])
	if rec.is_empty():
		return
	var pl: Vector3 = hit["position"]
	var nl: Vector3 = hit["normal"]
	rec["mesh"] = str(eng.target.name)
	rec["pos"] = [pl.x, pl.y, pl.z]
	rec["n"] = [nl.x, nl.y, nl.z]
	rec = InscriptionData.sanitize_one(rec)
	if rec.is_empty():
		return
	_ins_records()[_ins_sel] = rec
	_ins_commit()


## Поля и цвет палитры записываются в выбранную надпись: картинка строится заново (из кэша, если такая уже есть), место остаётся
func _ins_apply_selected() -> void:
	if _ins_sel < 0 or _ins_sel >= _ins_records().size():
		return
	await _ins_rebuild()
	if _ins_sel < 0 or _ins_sel >= _ins_records().size():
		return
	var old := InscriptionData.sanitize_one(_ins_records()[_ins_sel])
	if old.is_empty():
		return
	var p := _ins_params()
	var rec: Dictionary
	if int(p["type"]) == 1:
		var pid := _ins_resolve_picture(str(p["decal"]))
		if pid.is_empty():
			return
		rec = InscriptionData.make_image(pid, float(p["width_cm"]), float(p["angle"]), _color_btn.color,
			str(old["mesh"]), InscriptionData.pos_of(old), InscriptionData.normal_of(old))
	else:
		rec = InscriptionData.make(str(p["text"]), str(p["font"]), float(p["cap_m"]) * 100.0, float(p["mm"]), float(p["angle"]), p["text_color"],
			str(old["mesh"]), InscriptionData.pos_of(old), InscriptionData.normal_of(old), p["plate"])
	if rec.is_empty():
		return
	_ins_records()[_ins_sel] = rec
	_ins_commit()


func _ins_remove_selected() -> void:
	if _ins_sel >= 0 and _ins_sel < _ins_records().size():
		_ins_records().remove_at(_ins_sel)
		_ins_sel = -1
		_ins_commit()


func _ins_remove_last() -> void:
	if not _ins_records().is_empty():
		_ins_records().pop_back()
		if _ins_sel >= _ins_records().size():
			_ins_sel = -1
		_ins_commit()


## Убрать все надписи исполнения и временные копии замера
func _ins_clear() -> void:
	_ins_clear_stress()
	if not _ins_records().is_empty():
		_ins_records().clear()
		_ins_sel = -1
		_ins_commit()
	else:
		_ins_update_info()


func _ins_clear_stress() -> void:
	if _ins_stress_root != null and is_instance_valid(_ins_stress_root):
		_ins_stress_root.queue_free()
	_ins_stress_root = null


## Рамка выбранной надписи следует за её узлом (каждый кадр: узлы строятся заново при каждом применении исполнения)
func _ins_update_frame() -> void:
	var eng: ModelPick = _ins_pick() if _ins_active() else null
	var d: Decal = null
	if _ins_active() and _ins_sel >= 0 and eng != null and eng.is_built and eng.target != null:
		d = InscriptionApplier.decal_of(eng.target, _ins_sel)
	if d == null:
		if _ins_frame != null and is_instance_valid(_ins_frame):
			_ins_frame.visible = false
		return
	if _ins_frame == null or not is_instance_valid(_ins_frame):
		_ins_frame = PaintInscriptions.build_frame()
		screen.world.add_child(_ins_frame)
	_ins_frame.size = Vector3(d.size.x * PaintInscriptions.FRAME_SCALE, d.size.y, d.size.z * PaintInscriptions.FRAME_SCALE)
	_ins_frame.global_transform = d.global_transform
	_ins_frame.visible = true


## Оценка видеопамяти под картинку надписи, МБ. Калибровка по замерам (20 разных картинок по 650 тыс. px дали +272 МБ по монитору движка,
## 2.5 млн px дали +59 МБ): около 21 байта на пиксель картинки (RGBA8 с мипами 5.4 байта и копия в общем атласе декалей движка с запасом)
func _ins_mem_mb(w: int, h: int) -> float:
	return float(w * h) * PaintInscriptions.VRAM_BYTES_PER_PX / 1048576.0


## Прямоугольник на экране, который занимает опорный меш модели (для сетки замера); весь вид, если меш не виден
func _ins_screen_rect(eng: ModelPick) -> Rect2:
	var view: Vector2 = screen._view_area.size
	var cam: Camera3D = screen.world.camera
	var xf := eng.target.global_transform
	var aabb := eng.target.get_aabb()
	var rect := Rect2()
	var first := true
	for i in 8:
		var pt := xf * aabb.get_endpoint(i)
		if cam.is_position_behind(pt):
			continue
		var sp := cam.unproject_position(pt)
		if first:
			rect = Rect2(sp, Vector2.ZERO)
			first = false
		else:
			rect = rect.expand(sp)
	rect = rect.intersection(Rect2(Vector2.ZERO, view))
	return rect if not first and rect.size.x > 8.0 and rect.size.y > 8.0 else Rect2(Vector2.ZERO, view)


## Среднее, минимум и максимум поля key по списку замеров
func _ins_stat(list: Array, key: String) -> Vector3:
	var lo := INF
	var hi := -INF
	var sum := 0.0
	for m in list:
		var v := float(m[key])
		lo = minf(lo, v)
		hi = maxf(hi, v)
		sum += v
	return Vector3(sum / maxf(float(list.size()), 1.0), lo, hi)


## Замер нагрузки: n временных копий текущей надписи по сетке на мешу (в исполнение не попадают). Чередование «с надписями»
## и «без» (скрытие копий) три раза подряд: частоты GPU дрейфуют на несколько десятых миллисекунды, и однократное «до и после» этого не отличает
func _ins_stress() -> void:
	var eng: ModelPick = _ins_pick()
	if eng == null or not eng.is_built:
		return
	await _ins_rebuild()
	if _ins_data.is_empty():
		return
	_ins_clear_stress()
	var n := int(_ins_stress_n.value)
	var p := _ins_params()
	_ins_info.text = "Замер: идёт, не двигайте вид..."
	var vram0 := float(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED)) / 1048576.0
	_ins_stress_root = Node3D.new()
	_ins_stress_root.name = "InscriptionStress"
	eng.target.add_child(_ins_stress_root)
	var rect := _ins_screen_rect(eng)
	var cells := n * 4
	var cols := maxi(int(ceil(sqrt(float(cells) * rect.size.x / maxf(rect.size.y, 1.0)))), 1)
	var rows := maxi(int(ceil(float(cells) / float(cols))), 1)
	var placed := 0
	var mem := _ins_mem_mb(int(_ins_data["w"]), int(_ins_data["h"]))
	for cy in rows:
		for cx in cols:
			if placed >= n:
				break
			var hit := eng.raycast(screen.world.camera, rect.position + Vector2((cx + 0.5) / float(cols) * rect.size.x, (cy + 0.5) / float(rows) * rect.size.y))
			if hit.is_empty():
				continue
			var img := _ins_data
			if _ins_stress_unique.button_pressed and int(p["type"]) == 0:
				img = await InscriptionApplier.image_for(self, "%s %d" % [str(p["text"]), placed + 1], str(p["font"]), snappedf(float(p["cap_m"]), 0.0001), snappedf(float(p["mm"]), 0.01), p["plate"], p["text_color"])
				if img.is_empty() or _ins_stress_root == null or not is_instance_valid(_ins_stress_root):
					return
				if placed > 0:
					mem += _ins_mem_mb(int(img["w"]), int(img["h"]))
			var dec := PaintInscriptions.build_decal(img["tex"], _ins_size(img), Color.WHITE if not (p["plate"] as Dictionary).is_empty() else _color_btn.color)
			_ins_stress_root.add_child(dec)
			var nl: Vector3 = hit["normal"]
			dec.transform = Transform3D(PaintInscriptions.decal_basis(nl, PaintBrushes.decal_right(nl, float(p["angle"]))), hit["position"])
			placed += 1
	var on: Array = []
	var off: Array = []
	for r in 3:
		if _ins_stress_root == null or not is_instance_valid(_ins_stress_root):
			return
		_ins_stress_root.visible = true
		on.append(await _ins_measure(40))
		if _ins_stress_root == null or not is_instance_valid(_ins_stress_root):
			return
		_ins_stress_root.visible = false
		off.append(await _ins_measure(40))
	if _ins_stress_root == null or not is_instance_valid(_ins_stress_root):
		return
	_ins_stress_root.visible = true
	var g_on := _ins_stat(on, "gpu")
	var g_off := _ins_stat(off, "gpu")
	var c_on := _ins_stat(on, "cpu")
	var c_off := _ins_stat(off, "cpu")
	var d_on := _ins_stat(on, "draws")
	var d_off := _ins_stat(off, "draws")
	var vram1 := float(on[2]["vram"])
	var text := "Замер A/B x3%s: поставлено %d из %d. GPU без надписей %.2f мс (%.2f-%.2f), с надписями %.2f мс (%.2f-%.2f): разница %+.2f мс, на надпись %.3f мс. CPU %.2f -> %.2f мс, draw call %d -> %d, видеопамять по монитору %.0f -> %.0f МБ, оценка памяти картинок %.0f МБ." % [
		" (разные картинки)" if _ins_stress_unique.button_pressed and int(p["type"]) == 0 else " (одна картинка)", placed, n,
		g_off.x, g_off.y, g_off.z, g_on.x, g_on.y, g_on.z, g_on.x - g_off.x, (g_on.x - g_off.x) / maxf(float(placed), 1.0),
		c_off.x, c_on.x, int(d_off.x), int(d_on.x), vram0, vram1, mem]
	print(text)
	_ins_update_info()
	_ins_info.text = text + "\n" + _ins_info.text


## Среднее по frames кадров (после 10 кадров разгона): время кадра (упирается в vsync), время рендера GPU и CPU вьюпорта (от vsync не зависит), draw call, видеопамять
func _ins_measure(frames := 60) -> Dictionary:
	var vp = screen.world.camera.get_viewport().get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(vp, true)
	for i in 10:
		await get_tree().process_frame
	var t0 := Time.get_ticks_usec()
	var gpu := 0.0
	var cpu := 0.0
	for i in frames:
		await get_tree().process_frame
		gpu += RenderingServer.viewport_get_measured_render_time_gpu(vp)
		cpu += RenderingServer.viewport_get_measured_render_time_cpu(vp)
	var ms := float(Time.get_ticks_usec() - t0) / (1000.0 * float(frames))
	RenderingServer.viewport_set_measure_render_time(vp, false)
	return {"ms": ms, "gpu": gpu / float(frames), "cpu": cpu / float(frames), "draws": Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
		"vram": Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0, "decals": _ins_decals_in_scene()}


## Выбор образца: «Без образца» (плоский цвет выбранной краски) и образцы PaintSamples (цвет берётся из образца)
func _build_sample_row() -> void:
	var row := HBoxContainer.new()
	_brush_box.add_child(row)
	var l := Label.new()
	l.text = "Образец"
	l.custom_minimum_size = Vector2(100, 0)
	row.add_child(l)
	_sample_opt = OptionButton.new()
	_sample_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_sample_opt.tooltip_text = "Образец задаёт узор краски, цвет всегда даёт палитра: при выборе образца подставляется его типовой цвет (ржавчина рыжая и т. д.), его можно сменить. Образцы серые.\nСвои образцы: серые или светлые бесшовные картинки png, jpg, webp в папке data/library/paint_samples (альфа это рисунок; цветная картинка умножится на цвет палитры и исказится)"
	_sample_opt.item_selected.connect(func(i: int) -> void:
		if not _silent:
			var sid: String = "" if i == 0 or i > _sample_ids.size() else _sample_ids[i - 1]
			_tool_params[_tool]["sample"] = sid
			# образцы серые, цвет даёт палитра: при выборе встроенного образца подставляется его типовой цвет (рыжий для ржавчины и т. д.)
			if PaintSamples.HINT_COLORS.has(sid):
				_color_btn.color = PaintSamples.HINT_COLORS[sid])
	row.add_child(_sample_opt)
	_fill_sample_options()
	_sample_random_cb = CheckBox.new()
	_sample_random_cb.text = "Случайный рисунок образца"
	_sample_random_cb.tooltip_text = "Включено: каждый мазок и клик берёт свой участок образца (как грязь). Выключено: образец привязан к модели и мазок «проявляет» один и тот же рисунок"
	_sample_random_cb.toggled.connect(func(on: bool) -> void:
		if not _silent:
			_tool_params[_tool]["sample_random"] = on)
	_brush_box.add_child(_sample_random_cb)


## Список образцов: «Без образца», встроенные и файлы из папок со своими образцами (перечитываются)
func _fill_sample_options() -> void:
	PaintSamples.refresh()
	_sample_ids = PaintSamples.ids()
	_sample_opt.clear()
	_sample_opt.add_item("Без образца")
	for id in _sample_ids:
		_sample_opt.add_item(PaintSamples.title(id))
	if _tool_params.has(_tool):
		_sample_opt.select(_sample_ids.find(str(_tool_params[_tool]["sample"])) + 1)


## Ползунок параметра инструмента. key: size, flow, hardness, scatter или spacing; value_scale: сколько единиц ползунка
## в единице параметра (проценты: 100, пиксели: 1)
func _add_slider(caption: String, lo: float, hi: float, step: float, key: String, value_scale := 100.0) -> HSlider:
	var row := HBoxContainer.new()
	_brush_box.add_child(row)
	var l := Label.new()
	l.text = caption
	l.custom_minimum_size = Vector2(100, 0)
	row.add_child(l)
	var sl := HSlider.new()
	sl.min_value = lo
	sl.max_value = hi
	sl.step = step
	sl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sl.value_changed.connect(func(v: float) -> void:
		if not _silent:
			_tool_params[_tool][key] = v / value_scale
			if key == "relief_width":
				_request_relief())
	row.add_child(sl)
	return sl


func _sync_tool_sliders() -> void:
	var p: Dictionary = _tool_params[_tool]
	_silent = true
	_size_slider.value = float(p["size"]) * 100.0
	_flow_slider.value = float(p["flow"]) * 100.0
	_hard_slider.value = float(p["hardness"]) * 100.0
	_accumulate_cb.button_pressed = bool(p["accumulate"])
	_scatter_slider.value = float(p["scatter"]) * 100.0
	_spacing_slider.value = float(p["spacing"])
	_sample_size_slider.value = float(p["sample_size"]) * 100.0
	_relief_sens_slider.value = float(p["relief_sens"]) * 100.0
	_relief_width_slider.value = float(p["relief_width"])
	var is_mask := bool(p["mask_tool"])
	var stencil := is_mask and str(p["mask_kind"]) == "stencil"
	var picture := stencil                                    # инструмент ставит картинку (трафарет)
	var has_relief := float(p["relief"]) != 0.0 and not picture and not is_mask
	_relief_sens_slider.get_parent().visible = has_relief
	_relief_width_slider.get_parent().visible = has_relief
	_relief_note.visible = has_relief
	_relief_kind_row.visible = has_relief
	_relief_kind_opt.select(0 if float(p["relief"]) >= 0.0 else 1)
	_end_row.visible = bool(p["tips"]) and not stencil
	_end_opt.select(maxi(PaintBrushes.TIP_ORDER.find(str(p["end"])), 0))
	_hard_slider.get_parent().visible = not picture
	_accumulate_cb.visible = not picture and not is_mask
	_scatter_slider.get_parent().visible = not picture
	_spacing_slider.get_parent().visible = not picture
	for c in _sample_rows:
		c.visible = not is_mask
	# картинка трафарета: список, поворот, зеркало
	for c in _decal_rows:
		(c as Control).visible = picture
	_decal_angle_slider.value = float(p["decal_angle"])
	_decal_mirror_cb.button_pressed = bool(p["decal_mirror"])
	_decal_opt.select(maxi(_decal_ids.find(str(p["decal"])), 0))
	_mask_kind_opt.get_parent().visible = is_mask
	_mask_action_opt.get_parent().visible = is_mask and not stencil
	_stencil_cover_opt.get_parent().visible = stencil
	_mask_note.visible = is_mask
	_mask_clear_btn.visible = is_mask
	_mask_kind_opt.select(1 if stencil else 0)
	_mask_action_opt.select(0 if bool(p["mask_close"]) else 1)
	_stencil_cover_opt.select(0 if str(p["stencil_cover"]) == "ink" else 1)
	_sample_random_cb.button_pressed = bool(p["sample_random"])
	_sample_opt.select(_sample_ids.find(str(p["sample"])) + 1)
	_silent = false


## Инструменты, которым не хватает уровня правил, недоступны (серые, подсказка с нужным уровнем)
func _update_tool_levels(level: int) -> void:
	for id in PaintBrushes.ORDER:
		var need := int(PaintBrushes.PRESETS[id].get("level", PaintBrushes.DEFAULTS["level"]))
		var b: Button = _tool_buttons[id]
		b.disabled = level < need
		b.tooltip_text = "Нужен уровень покраски %d (правила: «Реалистичная»)" % need if level < need else ""
	if int(PaintBrushes.PRESETS[_tool].get("level", PaintBrushes.DEFAULTS["level"])) > level:
		_tool_buttons["brush"].button_pressed = true
		_select_tool("brush")
	# концы кисти по уровням правил; выбранный недоступный конец у всех инструментов сбрасывается на круг
	for i in PaintBrushes.TIP_ORDER.size():
		_end_opt.set_item_disabled(i, level < int(PaintBrushes.TIPS[PaintBrushes.TIP_ORDER[i]]["level"]))
	for id in PaintBrushes.ORDER:
		var te := str(_tool_params[id]["end"])
		if PaintBrushes.TIPS.has(te) and int(PaintBrushes.TIPS[te]["level"]) > level:
			PaintBrushes.apply_tip(_tool_params[id], "round", float(PaintBrushes.PRESETS[id]["size"]))
	# образцы доступны с уровня PaintSamples.LEVEL; выбранный образец при нехватке уровня сбрасывается
	for i in range(1, _sample_opt.item_count):
		_sample_opt.set_item_disabled(i, level < PaintSamples.LEVEL)
	_sample_opt.disabled = level < PaintSamples.LEVEL
	if level < PaintSamples.LEVEL:
		for id in PaintBrushes.ORDER:
			_tool_params[id]["sample"] = ""
		_sync_tool_sliders()


func _select_tool(id: String) -> void:
	_tool = id
	_sync_tool_sliders()
	_request_relief()


## Карта рельефа для сухой кисти и смывки: строится, когда выбран такой инструмент, и перестраивается при смене ширины
## кромки. Пока она не готова, штампы с рельефом движок пропускает. Параллельные запросы сводятся к одному циклу
func _request_relief() -> void:
	var eng: PaintEngine = screen.paint_engine if screen != null else null
	if eng == null or not eng.is_built or float(_tool_params[_tool]["relief"]) == 0.0:
		return
	_relief_want = float(_tool_params[_tool]["relief_width"])
	if _relief_busy:
		return
	_relief_busy = true
	_show_busy("Построение карты рельефа, ждите...")
	var shown := _brush_note.text
	while is_instance_valid(eng) and eng == screen.paint_engine and eng.is_built \
			and (not eng.relief_ready or not is_equal_approx(eng.relief_width, _relief_want)):
		_brush_note.text = "Строю карту рельефа..."
		await eng.build_relief(_relief_want)
	_relief_busy = false
	_hide_busy()
	if _brush_note.text == "Строю карту рельефа...":
		_brush_note.text = shown


func _set_mode(m: int) -> void:
	if m == _mode:
		return
	_mode = m
	_stroke_end()
	if m != MODE_BRUSH:
		_hide_busy()
	_apply_mode_visibility()
	if m == MODE_BRUSH:
		_enter_brush()
	elif m == MODE_INSCRIPTIONS:
		_enter_inscriptions()


## Вход в режим «Надписи»: списки шрифтов и картинок (файлы в папках могли появиться), картинка под курсор. Карта кисти не строится
func _enter_inscriptions() -> void:
	PaintDecals.refresh()       # новые файлы в папках картинок (раньше список обновлялся только при входе в «Кисть»)
	_fill_ins_fonts()
	_ins_update_info()
	_ins_rebuild()


func _apply_mode_visibility() -> void:
	var zones := _mode == MODE_ZONES
	_zone_cap.visible = zones
	_zone_opt.visible = zones
	_zone_row.visible = zones
	_finish_row.visible = zones and _paint_level() >= 2
	_brush_box.visible = _mode == MODE_BRUSH
	_ins_box.visible = _mode == MODE_INSCRIPTIONS


## Строит карту кисти (в потоке) и включает рисование. Если нельзя, возвращает «Заливку зон»
func _enter_brush() -> void:
	_fill_sample_options()                     # свои образцы и декали могли появиться в папке
	_fill_decal_options()
	_update_tool_levels(_paint_level())
	var need_build: bool = screen.paint_engine == null or not screen.paint_engine.is_built
	if need_build:
		_show_busy("Построение карты кисти, ждите...")
	_brush_note.text = "Построение карты кисти..."
	var ok: bool = await screen.ensure_paint_engine()
	if _mode != MODE_BRUSH:
		_hide_busy()
		return
	if ok:
		var eng: PaintEngine = screen.paint_engine
		var ms := int(eng.bake_info.get("ms", 0))
		var text := "Карта кисти готова (%d мс, мешей: %d, лист UV2 занят на %.0f%%, тексель около %.1f см). ЛКМ рисует, ПКМ вращает, колесо зум. Мазки сохраняются вместе с исполнением." % [ms, eng.meshes.size(), eng.fill_percent(), eng.texel_world * 100.0]
		if not eng.skipped.is_empty():
			text += "\nНе красятся (UV2 перекрывает другие меши): %s. Blender: «UV2: общий атлас»." % ", ".join(eng.skipped_names())
		_brush_note.text = text
		# Слой уже согласован с этим исполнением и движком (вышли в «Заливку зон» и вернулись): живые мазки,
		# ещё не сохранённые в файл, не трогаем. Иначе загрузить слой исполнения (или очистить, если его нет)
		if screen.paint_engine != _synced_engine or screen.variant != _synced_variant:
			await _sync_engine_from_variant()
		_hide_busy()
		_request_relief()
	else:
		_hide_busy()
		_brush_note.text = "Кисть недоступна для этой модели."
		_mode_zones_btn.button_pressed = true
		_set_mode(MODE_ZONES)


## Панелька поверх вида на время долгих построений (карта кисти, карта рельефа). Мышь сквозь неё проходит
func _show_busy(text: String) -> void:
	if screen == null or screen._view_area == null:
		return
	if _busy_box == null or not is_instance_valid(_busy_box):
		_busy_box = CenterContainer.new()
		_busy_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var panel := PanelContainer.new()
		panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var margin := MarginContainer.new()
		margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
		for side in ["margin_left", "margin_right"]:
			margin.add_theme_constant_override(side, 28)
		for side in ["margin_top", "margin_bottom"]:
			margin.add_theme_constant_override(side, 16)
		_busy_label = Label.new()
		_busy_label.add_theme_font_size_override("font_size", 20)
		margin.add_child(_busy_label)
		panel.add_child(margin)
		_busy_box.add_child(panel)
		screen._view_area.add_child(_busy_box)
	_busy_label.text = text
	_busy_box.visible = true


func _hide_busy() -> void:
	if _busy_box != null and is_instance_valid(_busy_box):
		_busy_box.visible = false


func exit() -> void:
	_stroke_end()
	_free_cursor()
	_hide_busy()


func view_input(event: InputEvent) -> bool:
	if _ins_active():
		return _ins_view_input(event)
	if _mode != MODE_BRUSH or screen.paint_engine == null or not screen.paint_engine.is_built:
		return false
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if (mb.button_index == MOUSE_BUTTON_WHEEL_UP or mb.button_index == MOUSE_BUTTON_WHEEL_DOWN) and mb.pressed and _wheel_adjust(mb):
			return true
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				_stroke_begin(mb.position)
			else:
				_stroke_end()
			return true
		if mb.button_index == MOUSE_BUTTON_RIGHT:
			# вид вращается левой кнопкой: правую отдаём ему как левую
			var e := mb.duplicate() as InputEventMouseButton
			e.button_index = MOUSE_BUTTON_LEFT
			screen.world.handle_gui_input(e)
			return true
	elif event is InputEventMouseMotion and _stroke_active:
		_stroke_move((event as InputEventMouseMotion).position)
	return false


## Колесо с модификатором меняет параметры кисти (как у кистей рельефа: Alt + колесо радиус): Alt размер, Ctrl жёсткость, Shift поток.
## Колесо без модификатора остаётся зумом вида. true: событие поглощено (камера не зумится)
func _wheel_adjust(mb: InputEventMouseButton) -> bool:
	var dir := 1.0 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else -1.0
	if mb.alt_pressed:
		_nudge_size(dir)
	elif mb.ctrl_pressed:
		_nudge_slider(_hard_slider, dir * WHEEL_STEP_HARD, "Жёсткость")
	elif mb.shift_pressed:
		_nudge_slider(_flow_slider, dir * WHEEL_STEP_FLOW, "Поток")
	else:
		return false
	get_viewport().set_input_as_handled()
	return true


## Размер кисти умножается на WHEEL_SIZE_FACTOR в степени dir (щелчок вверх больше, вниз меньше)
func _nudge_size(dir: float) -> void:
	_size_slider.value = clampf(_size_slider.value * pow(WHEEL_SIZE_FACTOR, dir), _size_slider.min_value, _size_slider.max_value)
	_status.text = "Размер кисти %.1f%%" % _size_slider.value


## Сдвиг ползунка параметра на delta (проценты) в границах; скрытый у этого инструмента ползунок не трогаем
func _nudge_slider(sl: HSlider, delta: float, caption: String) -> void:
	if not sl.get_parent().visible:
		return
	sl.value = clampf(sl.value + delta, sl.min_value, sl.max_value)
	_status.text = "%s %.0f%%" % [caption, sl.value]


## Колесо в режиме «Надписи» (как у кисти): Alt + колесо размер (высота букв у текста, ширина у картинки), Shift + колесо поворот.
## Колесо без модификатора остаётся зумом вида. true: событие поглощено
func _ins_wheel_adjust(mb: InputEventMouseButton) -> bool:
	var dir := 1.0 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else -1.0
	if mb.alt_pressed:
		_ins_nudge_size(dir)
	elif mb.shift_pressed:
		var v := _ins_angle.value + dir * WHEEL_STEP_ANGLE
		_ins_angle.value = wrapf(v, _ins_angle.min_value, _ins_angle.max_value) if (v < _ins_angle.min_value or v > _ins_angle.max_value) else v
		_status.text = "Поворот %.0f°" % _ins_angle.value
	else:
		return false
	get_viewport().set_input_as_handled()
	return true


## Размер надписи умножается на WHEEL_SIZE_FACTOR в степени dir: высота букв у текста, ширина у картинки
func _ins_nudge_size(dir: float) -> void:
	var sb: SpinBox = _ins_width if _ins_type() == 1 else _ins_cap
	sb.value = clampf(sb.value * pow(WHEEL_SIZE_FACTOR, dir), sb.min_value, sb.max_value)
	_status.text = "%s %.1f см" % ["Ширина" if _ins_type() == 1 else "Высота букв", sb.value]


## Ввод в режиме «Надписи»: ЛКМ работает с надписями (поставить, выбрать, переставить), ПКМ вращает вид, мазков нет
func _ins_view_input(event: InputEvent) -> bool:
	if not (event is InputEventMouseButton):
		return false
	var mb := event as InputEventMouseButton
	if (mb.button_index == MOUSE_BUTTON_WHEEL_UP or mb.button_index == MOUSE_BUTTON_WHEEL_DOWN) and mb.pressed and _ins_wheel_adjust(mb):
		return true
	if mb.button_index == MOUSE_BUTTON_LEFT:
		if mb.pressed:
			_ins_click(mb.position)
		return true
	if mb.button_index == MOUSE_BUTTON_RIGHT:
		# вид вращается левой кнопкой: правую отдаём ему как левую
		var e := mb.duplicate() as InputEventMouseButton
		e.button_index = MOUSE_BUTTON_LEFT
		screen.world.handle_gui_input(e)
		return true
	return false


func handle_key(event: InputEventKey) -> bool:
	if _ins_active():
		if (event.physical_keycode == KEY_PERIOD or event.physical_keycode == KEY_COMMA) and not event.ctrl_pressed and not event.alt_pressed:
			_ins_nudge_size(1.0 if event.physical_keycode == KEY_PERIOD else -1.0)      # запасной ввод размера (Alt + колесо перехватывают некоторые оконные менеджеры)
			return true
		if event.keycode == KEY_DELETE and not event.ctrl_pressed:
			_ins_remove_selected()
			return true
		if event.ctrl_pressed and event.keycode == KEY_Z and not event.shift_pressed:
			_ins_remove_last()
			return true
		return false
	# запасной ввод размера кисти: на некоторых оконных менеджерах Alt + колесо перехватывается системой (как у кисти рельефа)
	if _mode == MODE_BRUSH and not event.ctrl_pressed and not event.alt_pressed and (event.physical_keycode == KEY_PERIOD or event.physical_keycode == KEY_COMMA):
		_nudge_size(1.0 if event.physical_keycode == KEY_PERIOD else -1.0)
		return true
	if _mode != MODE_BRUSH or not event.ctrl_pressed:
		return false
	if event.keycode == KEY_Z and not event.shift_pressed:
		_on_undo()
		return true
	if event.keycode == KEY_Y or (event.keycode == KEY_Z and event.shift_pressed):
		_on_redo()
		return true
	return false


## Контур кисти (и рамка надписи) под курсором: показывается в режимах «Кисть» и «Надписи», когда мышь над видом (не над панелями и не при вращении
## вида), и попадает в модель. Обновляется каждый кадр: вид может двигаться при неподвижной мыши (колесо, вращение)
func _update_cursor() -> void:
	var eng: PaintEngine = screen.paint_engine if screen != null else null
	var ins := _ins_active()
	var ray: Variant = _ins_pick() if ins else eng     # у обоих есть raycast(camera, mouse) и target
	var ray_ok: bool = (ins and ray != null) or (_mode == MODE_BRUSH and eng != null and eng.is_built)
	var hovered: Control = get_viewport().gui_get_hovered_control() if is_inside_tree() else null
	var over_view: bool = hovered != null and hovered == screen._view_area
	var over_panel: bool = hovered != null and not over_view and (hovered == self or is_ancestor_of(hovered))
	var active: bool = ray_ok and is_visible_in_tree() \
		and (over_view or over_panel) \
		and not Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT) and not Input.is_mouse_button_pressed(MOUSE_BUTTON_MIDDLE)
	if not active:
		if _cursor != null:
			_cursor.hide_cursor()
		return
	if ray != _preview_engine:
		_preview_engine = ray
		_preview_ok = false
	var xf: Transform3D = ray.target.global_transform
	if over_view:
		var hit: Dictionary = ray.raycast(screen.world.camera, screen._view_area.get_local_mouse_position())
		if hit.is_empty():
			if _cursor != null:
				_cursor.hide_cursor()
			return
		_preview_pos = hit["position"]
		_preview_normal = hit["normal"]
		_preview_ok = true
	else:
		# Мышь над панелью (ползунки размера, жёсткости): кольцо остаётся там, где мышь была над моделью,
		# а если оно ушло за кадр или такой точки ещё нет, берётся точка в центре вида
		if not _preview_ok or not _on_screen(xf * _preview_pos):
			var center: Dictionary = ray.raycast(screen.world.camera, screen._view_area.size * 0.5)
			if center.is_empty():
				if _cursor != null:
					_cursor.hide_cursor()
				return
			_preview_pos = center["position"]
			_preview_normal = center["normal"]
			_preview_ok = true
	if _cursor == null or not is_instance_valid(_cursor):
		_cursor = PaintCursor.new()
		screen.world.add_child(_cursor)
	if _ins_active() and (_ins_action() == 1 or _ins_data.is_empty()):
		_cursor.hide_cursor()       # выбор надписи (рамка выбранной сама) или картинка ещё не построена: контура кисти нет
		return
	var p: Dictionary = _tool_params[_tool]
	# направление конца: у «по мазку» последнее направление мазка, иначе по оси Y модели (случайный угол заранее неизвестен)
	var mode := "stroke" if str(p["rotate"]) == "stroke" else "fixed"
	var t_root := PaintBrushes.tangent(_preview_normal, mode, Vector3.ZERO, null, 0.0, _stroke_tan)
	var stencil_preview := bool(p["mask_tool"]) and str(p["mask_kind"]) == "stencil"
	if stencil_preview:
		# трафарет: рамка по пропорциям картинки, сама картинка полупрозрачно, как ляжет с текущими поворотом и зеркалом
		var did := str(p["decal"])
		p = p.duplicate()
		p["shape"] = "box"
		p["box"] = PaintDecals.aspect_box(did)
		p["hardness"] = 0.0
		p["scatter"] = 0.0
		p["decal_tex"] = PaintDecals.flipped_texture(did) if bool(p["decal_mirror"]) else PaintDecals.texture(did)
		p["decal_color"] = Color(1.0, 0.35, 0.35)
		t_root = PaintBrushes.decal_right(_preview_normal, float(p["decal_angle"]))
	var sc := xf.basis.get_scale()
	var radius := 0.0
	if not ins:
		radius = eng.radius_for(float(p["size"])) * (sc.x + sc.y + sc.z) / 3.0
	if ins:
		# надпись: рамка по размеру картинки текста и сама картинка полупрозрачно, как ляжет с текущим поворотом
		var ws := _ins_size(_ins_data) * ((sc.x + sc.y + sc.z) / 3.0)      # курсор в мире: размер в единицах модели на масштаб модели
		p = p.duplicate()
		p["shape"] = "box"
		p["box"] = Vector2(ws.x / ws.y, 1.0)
		p["hardness"] = 0.0
		p["scatter"] = 0.0
		p["decal_tex"] = _ins_data["tex"]
		p["decal_color"] = Color.WHITE if not (_ins_params()["plate"] as Dictionary).is_empty() else _color_btn.color     # у таблички цвета в картинке
		t_root = PaintBrushes.decal_right(_preview_normal, _ins_angle.value)
		radius = ws.y * 0.5
	_cursor.show_at(xf * _preview_pos, (xf.basis.inverse().transposed() * _preview_normal).normalized(),
		(xf.basis * t_root).normalized(), radius, p)


## Точка мира в кадре вида (перед камерой и внутри области вида)
func _on_screen(world_pos: Vector3) -> bool:
	var cam: Camera3D = screen.world.camera
	if cam.is_position_behind(world_pos):
		return false
	return Rect2(Vector2.ZERO, screen._view_area.size).has_point(cam.unproject_position(world_pos))


func _free_cursor() -> void:
	if _cursor != null and is_instance_valid(_cursor):
		_cursor.queue_free()
	_cursor = null


func _process(_delta: float) -> void:
	_ins_update_frame()
	_update_cursor()
	if _stroke_active and bool(_tool_params[_tool]["accumulate"]):
		_stamp_at(_last_pos)
	if _undo_btn != null and _brush_box.visible and screen != null and screen.paint_engine != null:
		_undo_btn.disabled = not screen.paint_engine.can_undo()
		_redo_btn.disabled = not screen.paint_engine.can_redo()


func _stroke_begin(pos: Vector2) -> void:
	_stroke_active = true
	_last_pos = pos
	_carry_px = 0.0
	_travel_px = 0.0
	_stroke_prev_ok = false
	_stroke_tan = Vector3.ZERO
	_rng.randomize()
	_sample_shift = Vector2(_rng.randf(), _rng.randf()) if bool(_tool_params[_tool]["sample_random"]) else Vector2.ZERO
	screen.paint_engine.begin_stroke()
	_stamp_at(pos)


## Штампы вдоль отрезка мыши с шагом spacing инструмента (остаток шага переносится на следующее движение)
func _stroke_move(pos: Vector2) -> void:
	var tp: Dictionary = _tool_params[_tool]
	if bool(tp["mask_tool"]) and str(tp["mask_kind"]) == "stencil":
		return                                  # трафарет: один штамп на нажатие
	var dist := pos.distance_to(_last_pos)
	if dist <= 0.0:
		return
	var spacing := maxf(float(_tool_params[_tool]["spacing"]), 1.0)
	var d := spacing - _carry_px
	var count := 0
	while d <= dist and count < STROKE_MAX_STEPS:
		_stamp_at(_last_pos.lerp(pos, d / dist), spacing)
		d += spacing
		count += 1
	_carry_px = dist - (d - spacing)
	_last_pos = pos


func _stroke_end() -> void:
	if not _stroke_active:
		return
	_stroke_active = false
	if screen != null and screen.paint_engine != null:
		screen.paint_engine.end_stroke()


## Один штамп в точке экрана. step_px: сколько пикселей мазка пройдено с прошлого штампа (запас краски сухой кисти)
func _stamp_at(pos: Vector2, step_px := 0.0) -> void:
	var eng: PaintEngine = screen.paint_engine
	if eng == null or not eng.is_built:
		return
	var hit := eng.raycast(screen.world.camera, pos)
	if hit.is_empty():
		return
	_travel_px += step_px
	var p: Dictionary = _tool_params[_tool]
	var n: Vector3 = hit["normal"]
	var at: Vector3 = hit["position"]
	if bool(p["mask_tool"]) and str(p["mask_kind"]) == "stencil":
		# трафарет: один штамп картинки на нажатие, повёрнутой на decal_angle
		var d_opts := PaintBrushes.stamp_opts(p, PaintBrushes.decal_right(n, float(p["decal_angle"])), 1.0)
		eng.stamp(at, n, eng.radius_for(float(p["size"])), _color_btn.color, float(p["flow"]), 1.0, false, d_opts)
		return
	var jit := float(p["jitter"])
	var radius := eng.radius_for(float(p["size"])) * (1.0 + _rng.randf_range(-1.0, 1.0) * jit * 0.5)
	# направление конца: по мазку (смещение на модели), случайное или по оси Y; без движения прежнее
	var move := at - _stroke_prev if _stroke_prev_ok else Vector3.ZERO
	var base := PaintBrushes.tangent(n, str(p["rotate"]), move, _rng, 0.0, _stroke_tan)
	if str(p["rotate"]) == "stroke" and move.length() > 0.00001:
		_stroke_tan = base
	_stroke_prev = at
	_stroke_prev_ok = true
	var tan_dir := PaintBrushes.jittered(n, base, jit, _rng)
	var center := at + PaintBrushes.scatter_offset(n, tan_dir, radius, float(p["scatter"]), _rng)
	var opts := PaintBrushes.stamp_opts(p, tan_dir, PaintBrushes.load_left(p, _travel_px))
	opts["sample_shift"] = _sample_shift
	var erase := bool(p["erase"]) or (bool(p["mask_tool"]) and not bool(p["mask_close"]))     # открыть скотч стирает маску
	eng.stamp(center, n, radius, _color_btn.color, float(p["flow"]), float(p["hardness"]), erase, opts)


func _on_undo() -> void:
	if screen.paint_engine != null:
		screen.paint_engine.undo()


func _on_redo() -> void:
	if screen.paint_engine != null:
		screen.paint_engine.redo()


func _on_clear_layer() -> void:
	if screen.paint_engine != null:
		screen.paint_engine.clear()
