extends Control

# XX claude-library (новый файл)
########################
## ModelStudio. Model Studio: прежнее тело экрана Library (ATTN_22 §22.5.4, шаг L1b)
########################
## Каталог слева, окно модели по центру (один 3D-мир, StudioWorld как в Icon Studio), сменные рабочие области справа,
## над ними полоса вкладок областей и правил, внизу подсказка. Интерфейс собирается кодом.
## Пауза, 3D игры, верхняя полоса студий и закрытие экрана принадлежат оболочке LibraryScreen; окном студия не управляет.
## Объект показывает StudioWorld через EntityFactory (как в игре), в своём World3D. Закрытая модель показывается силуэтом.
## Оболочка вызывает shutdown() при закрытии: объект убирается через kill_me (снимает регистрацию в PGM).

## Поставить выбранную модель в игре (L4): оболочка закрывает экран, ModeController включает Build с этим исполнением.
## variant пуст, если покраски нет
signal place_requested(setting: EntitySetting, variant: Dictionary)
## Движок кисти построен (true) или недоступен (false): его ждёт область «Покраска» (C2.1)
signal paint_engine_ready(ok: bool)
## XX claude-library I2: «Применить к вагону» или «Применить ко всем однотипным» (правка стоящего объекта). variant как у place_requested
signal apply_requested(variant: Dictionary, all_of_type: bool)

const StudioWorld := preload("res://core/library/icon_studio/studio_world.gd")
const StudioSettings := preload("res://core/library/icon_studio/studio_settings.gd")
const StageClean := preload("res://core/library/stage/stage_clean.gd")
const Overview := preload("res://core/library/workspace/overview.gd")
const Paint := preload("res://core/library/workspace/paint.gd")
const Building := preload("res://core/library/workspace/building.gd")

const SETTINGS_PATH := "user://library.cfg"
## Кадров «settle» после создания объекта (как DEFAULT_SETTLE в Icon Studio)
const SETTLE_FRAMES := 2
## Цвет силуэта закрытой модели (ATTN_22 §22.7.1)
const SILHOUETTE_COLOR := Color(0.13, 0.14, 0.16)
## Области экрана: id, название, включена ли (остальные включаются шагами L3 и дальше)
const WORKSPACE_TABS := [
	[&"overview", "Осмотр", true],
	[&"paint", "Покраска", true],
	[&"parts", "Детали", false],
	[&"fit", "Свет", false],
	[&"test", "Стенд", false],
	[&"building", "Здания", true],
	[&"kit", "Сборка", false],
	[&"restore", "Реставрация", false],
]
const HINT_TEXT := "ЛКМ: вращать   ·   Shift+ЛКМ, СКМ, ПКМ: сдвиг   ·   колесо: зум   ·   F: вписать   ·   1–6: ракурс (Shift: сохранить)   ·   Esc: назад"

## Выставляет оболочка до add_child: Library открыта оверлеем поверх игры (кнопка «В игру» доступна)
var embedded := false

var rules: LibraryRules
var profile: LibraryProfile
var settings: StudioSettings
var world: StudioWorld
var stage: LibraryStage
var workspace: LibraryWorkspace
var catalog: LibraryCatalog
## Движок кисти показанной модели (C2.1): строится по требованию в режиме «Кисть», освобождается при смене модели
var paint_engine: PaintEngine
## имя меша -> материал накладки слоя кисти: VariantApplier вставляет его в цепочку material.next_pass
var paint_overlays: Dictionary = {}
## Буфер исполнения показанной модели: его правит рабочая область «Покраска». Сбрасывается при выборе другой модели
var variant: ModelVariant = ModelVariant.new()

## XX claude-library I2: правка стоящего объекта. Задаёт LibraryScreen до входа в дерево: открыться на этой модели с копией исполнения.
## edit_setting null: обычный запуск
var edit_setting: EntitySetting
var edit_variant: Dictionary = {}
var edit_same_type_count := 0
var _pending_variant: ModelVariant
var _apply_btn: Button
var _apply_all_btn: Button
var _confirm_all: ConfirmationDialog
## Показанная модель (null, пока ничего не выбрано)
var current_setting: EntitySetting:
	get:
		return _current

var _viewport: SubViewport
const LEFT_MIN_WIDTH := 220                # каталог можно сузить перетаскиванием границы до этой ширины
static var _saved_split_offset := 0       # положение границы каталог/изображение в этой сессии (0: как по умолчанию)
static var _saved_catalog_hidden := false # каталог свёрнут совсем (кнопка у края изображения), помнится в этой сессии

var _view_area: PanelContainer
var _right_box: VBoxContainer
var _rules_label: Label
var _current: EntitySetting
var _closing := false
var _tab_buttons := {}      # id области -> Button
var _place_btn: Button
var _subject_ready := false
var _engine_building := false
var _last_info: Dictionary = {}
var _last_ms := 0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP

	settings = StudioSettings.new()
	settings.name = "StudioSettings"
	settings.path = SETTINGS_PATH
	add_child(settings)

	profile = VariantIO.load_profile()
	rules = LibraryRules.from_dict(profile.rules) if not profile.rules.is_empty() else LibraryRules.make(LibraryRules.Source.SANDBOX, LibraryRules.Preset.STANDARD)

	_build_ui()
	_build_world()
	_set_workspace(Overview.new())

	# Размеры контейнеров известны только после первого кадра раскладки
	await get_tree().process_frame
	_select_last()


func _exit_tree() -> void:
	if settings:
		settings.flush()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST and settings:
		settings.flush()


func _unhandled_key_input(event: InputEvent) -> void:
	var k := event as InputEventKey
	if k == null or not k.pressed or k.echo:
		return
	if workspace != null and workspace.handle_key(k):
		get_viewport().set_input_as_handled()
	elif k.keycode == KEY_F:
		world.fit()
		get_viewport().set_input_as_handled()


## Оболочка спрашивает перед выходом из экрана: proceed выполняется сразу или не выполняется,
## если область не отпускает (несохранённая работа, область сама спросит игрока)
func request_leave(proceed: Callable) -> void:
	if workspace != null and not workspace.can_leave():
		return
	proceed.call()


## Закрытие экрана: оболочка вызывает один раз. kill_me снимает регистрацию объекта в PGM;
## просто освободить дерево недостаточно
func shutdown() -> void:
	if _closing:
		return
	_closing = true
	if workspace != null:
		workspace.exit()
	if world != null:
		_free_paint_engine()
	world.clear_subject()


# ==========================================
# ИНТЕРФЕЙС
# ==========================================

func _build_ui() -> void:
	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 8)
	add_child(margin)
	# set_anchors_preset без offsets оставляет прежний (нулевой) размер, поэтому именно _and_offsets_
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 6)
	margin.add_child(root)
	root.add_child(_build_header())

	# Граница между каталогом и изображением перетаскивается (вид можно делать больше); положение помнится до выхода из игры
	var body := HSplitContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 10)
	body.add_theme_constant_override("minimum_grab_thickness", 10)
	root.add_child(body)
	var left := _build_left()
	left.size_flags_horizontal = Control.SIZE_FILL
	body.add_child(left)
	var rest := HBoxContainer.new()
	rest.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rest.add_theme_constant_override("separation", 6)
	# Узкая кнопка у края изображения сворачивает каталог совсем (больше места модели) и возвращает его
	var fold := Button.new()
	fold.flat = true
	fold.custom_minimum_size = Vector2(16, 0)
	fold.size_flags_vertical = Control.SIZE_EXPAND_FILL
	fold.focus_mode = Control.FOCUS_NONE
	fold.pressed.connect(func() -> void:
		_saved_catalog_hidden = not _saved_catalog_hidden
		_apply_catalog_fold(left, fold))
	rest.add_child(fold)
	rest.add_child(_build_center())
	rest.add_child(_build_right())
	body.add_child(rest)
	body.split_offset = _saved_split_offset
	body.dragged.connect(func(offset: int) -> void:
		_saved_split_offset = offset)
	_apply_catalog_fold(left, fold)

	var hint := Label.new()
	hint.text = HINT_TEXT
	hint.modulate = Color(1, 1, 1, 0.6)
	root.add_child(hint)


## Полоса вкладок областей и правил (вторая полоса под верхней полосой оболочки)
func _build_header() -> Control:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 8)

	var group := ButtonGroup.new()
	for t in WORKSPACE_TABS:
		var b := Button.new()
		b.text = t[1]
		b.toggle_mode = true
		b.button_group = group
		b.disabled = not t[2]
		b.button_pressed = t[0] == &"overview"
		if b.disabled:
			b.tooltip_text = "Включится в следующих шагах (ATTN_22 §22.9)"
		else:
			b.pressed.connect(_on_tab.bind(t[0]))
		_tab_buttons[t[0]] = b
		h.add_child(b)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(spacer)

	_rules_label = Label.new()
	_rules_label.text = "Правила: " + rules.label()
	h.add_child(_rules_label)
	if Global.debug_mode:
		var cycle := Button.new()
		cycle.text = "Правила ⟳"
		cycle.tooltip_text = "Отладка: переключить источник (песочница, кампания) и пресет сложности"
		cycle.pressed.connect(_on_cycle_rules)
		h.add_child(cycle)
	return h


## Свернуть или показать каталог: скрытая панель не занимает места, изображение растягивается на всю ширину; кнопка показывает, что будет по нажатию
func _apply_catalog_fold(left: Control, fold: Button) -> void:
	left.visible = not _saved_catalog_hidden
	fold.text = "»" if _saved_catalog_hidden else "«"
	fold.tooltip_text = "Показать каталог" if _saved_catalog_hidden else "Свернуть каталог (больше места для модели)"


func _build_left() -> Control:
	var p := PanelContainer.new()
	p.custom_minimum_size = Vector2(LEFT_MIN_WIDTH, 0)
	catalog = LibraryCatalog.new(rules, profile)
	catalog.object_selected.connect(_show_object)
	p.add_child(catalog)
	return p


func _build_center() -> Control:
	_view_area = PanelContainer.new()
	_view_area.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_view_area.custom_minimum_size = Vector2(320, 240)
	_view_area.mouse_filter = Control.MOUSE_FILTER_STOP
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.1, 0.1, 0.11)
	_view_area.add_theme_stylebox_override("panel", bg)
	return _view_area


func _build_right() -> Control:
	var p := PanelContainer.new()
	p.custom_minimum_size = Vector2(320, 0)
	var v := VBoxContainer.new()
	p.add_child(v)
	_right_box = VBoxContainer.new()
	_right_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	v.add_child(_right_box)
	v.add_child(HSeparator.new())
	_place_btn = Button.new()
	_place_btn.text = "Дублировать в игру"
	_place_btn.disabled = true
	_place_btn.tooltip_text = "Поставить выбранную модель в игре вместе с покраской. Доступно при запуске из игры"
	_place_btn.pressed.connect(_on_place_pressed)
	v.add_child(_place_btn)
	if edit_setting != null:
		_build_apply_buttons(v)
	return p


# ==========================================
# 3D-МИР
# ==========================================

func _build_world() -> void:
	var svc := SubViewportContainer.new()
	svc.stretch = true
	svc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_view_area.add_child(svc)

	# Отдельный World3D: объекты Library не видны игре и не видят её (в том числе физика)
	var studio_world3d := World3D.new()
	_viewport = SubViewport.new()
	_viewport.world_3d = studio_world3d
	_viewport.msaa_3d = Viewport.MSAA_4X
	_viewport.handle_input_locally = false
	svc.add_child(_viewport)

	world = StudioWorld.new()
	world.name = "StudioWorld"
	_viewport.add_child(world)
	_view_area.gui_input.connect(_on_view_input)
	var views: Array[SubViewport] = [_viewport]
	world.register_views(views, null)

	stage = StageClean.new()
	stage.apply(world)


# ==========================================
# КАТАЛОГ И ПОКАЗ ОБЪЕКТА
# ==========================================

## Последний показанный объект (или первый в списке), без повторной загрузки, если он уже выбран
func _select_last() -> void:
	if edit_setting != null:
		# правка стоящего объекта: его модель и копия его исполнения (буфер берёт _show_object)
		_pending_variant = ModelVariant.from_dict(edit_variant)
		_pending_variant.base = String(edit_setting.get_key())
		if catalog.select_key(edit_setting.get_key()):
			return
		_pending_variant = null
		push_warning("Library: модель %s правки объекта не найдена в каталоге" % edit_setting.get_key())
	var last := str(settings.get_value("state", "last_key", ""))
	if last != "" and catalog.select_key(StringName(last)):
		return
	var first := catalog.first_visible_key()
	if first != &"":
		catalog.select_key(first)


## keep_variant: оставить буфер исполнения (перезагрузка той же модели при смене правил)
func _show_object(s: EntitySetting, keep_variant := false) -> void:
	if s == _current:
		return
	_current = s
	_subject_ready = false
	_update_apply_buttons()
	_free_paint_engine()
	if not keep_variant:
		if _pending_variant != null and _pending_variant.base == String(s.get_key()):
			variant = _pending_variant      # правка стоящего объекта: исполнение объекта
		else:
			variant = ModelVariant.new()
			variant.base = String(s.get_key())
		_pending_variant = null
	settings.set_value("state", "last_key", String(s.get_key()))
	if workspace != null:
		workspace.on_loading(s)
	var t0 := Time.get_ticks_msec()
	var info: Dictionary = await world.set_subject(s, StudioWorld.SOURCE_ENTITY, SETTLE_FRAMES)
	if info.stale or s != _current or _closing:
		return
	if info.ok:
		world.fit()
		# Закрытая модель: тёмный силуэт без материалов (ATTN_22 §22.7.1)
		if catalog.is_locked(s.get_key()):
			_apply_silhouette(world.subject)
		elif not ModelVariant.is_plain(variant.to_dict()):
			show_variant_layers()   # заливка зон, сохранённые слои кисти (накладки из файлов) и надписи
	_subject_ready = info.ok
	_last_info = info
	_last_ms = Time.get_ticks_msec() - t0
	_place_btn.disabled = not embedded or not info.ok or catalog.is_locked(s.get_key())
	_update_apply_buttons()
	if workspace != null:
		workspace.on_subject(s, info, _last_ms)


func _apply_silhouette(root: Node) -> void:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = SILHOUETTE_COLOR
	_silhouette_walk(root, mat)


func _silhouette_walk(n: Node, mat: Material) -> void:
	if n is MeshInstance3D:
		(n as MeshInstance3D).material_override = mat
		(n as MeshInstance3D).material_overlay = null
	for c in n.get_children():
		_silhouette_walk(c, mat)


# ==========================================
# ИСПОЛНЕНИЕ МОДЕЛИ (L3, L4)
# ==========================================

## Меши кузова показанной модели (C_Visual.mesh_nodes). Тележки и колёса строятся позже и сюда не входят
func body_meshes() -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	var ent := world.subject as Entity if world != null else null
	if ent == null or not is_instance_valid(ent):
		return out
	var vis := ent.get_comp(C_Visual) as C_Visual
	if vis == null:
		return out
	for m in vis.mesh_nodes:
		if is_instance_valid(m):
			out.append(m)
	return out


## Применить буфер исполнения к показанной модели (идемпотентно: повторное применение не наслаивает материалы)
func apply_variant() -> void:
	VariantApplier.apply(body_meshes(), variant.to_dict(), paint_overlays)


## Событие мыши в 3D-виде: сначала область (кисть), иначе камера студии
func _on_view_input(event: InputEvent) -> void:
	if workspace != null and workspace.view_input(event):
		return
	world.handle_gui_input(event)


## Строит движок кисти для мешей кузова с UV2 (один слой на общий атлас, карта позиций в потоке). Меши с UV2 вне общего
## атласа (перекрытие) и меши без UV2 не красятся, но закрывают краску. false: подходящих мешей нет или модель сменилась.
## Параллельные вызовы ждут общий результат (сигнал paint_engine_ready)
func ensure_paint_engine() -> bool:
	if paint_engine != null and paint_engine.is_built:
		return true
	# Идёт построение (возможно, для прежней модели): дождаться и проверить заново
	while _engine_building:
		await paint_engine_ready
	if paint_engine != null and paint_engine.is_built:
		return true
	var bodies := body_meshes()
	var cands := PaintEngine.candidates(bodies)
	if cands.is_empty():
		return false
	var blockers: Array = []
	for m in bodies:
		if not cands.has(m):
			blockers.append(m)
	_engine_building = true
	var eng := PaintEngine.new()
	eng.name = "PaintEngine"
	add_child(eng)
	paint_engine = eng
	var ok := await eng.setup(cands, PaintEngine.DEFAULT_RES, blockers)
	_engine_building = false
	# Пока строилась карта, модель могла смениться (движок отцеплен)
	if not ok or paint_engine != eng:
		eng.queue_free()
		if paint_engine == eng:
			paint_engine = null
		paint_engine_ready.emit(false)
		return false
	paint_overlays = {}
	for mesh_name in eng.mesh_names():
		paint_overlays[mesh_name] = eng.make_overlay()
	apply_variant()
	paint_engine_ready.emit(true)
	return true


## Освободить движок и накладку (смена модели, закрытие). Строящийся движок дожидается конца карты и удаляется сам
func _free_paint_engine() -> void:
	if paint_engine != null and paint_engine.is_built:
		paint_engine.queue_free()
	paint_engine = null
	paint_overlays = {}


## Сохранённые слои кисти загруженного исполнения без движка: статичные накладки из PNG-файлов (движка ещё нет)
func show_variant_layers() -> void:
	paint_overlays = {}
	for layer in PaintData.texture_layers(variant.paint):
		if not bool(layer.get("visible", true)):
			continue
		var tex := PaintLayers.texture_from_png(VariantIO.layer_bytes(layer, variant.id))     # файл исполнения или байты внутри (вагон из игры)
		if tex == null:
			continue
		for mesh_name in PaintData.layer_meshes(layer):
			paint_overlays[mesh_name] = PaintLayers.make_overlay(tex)
	apply_variant()


func is_current_locked() -> bool:
	return _current != null and catalog.is_locked(_current.get_key())


## Кнопки правки стоящего объекта (только при запуске с edit_setting): применить к нему и ко всем однотипным
func _build_apply_buttons(box: VBoxContainer) -> void:
	_apply_btn = Button.new()
	_apply_btn.text = "Применить к вагону"
	_apply_btn.disabled = true
	_apply_btn.tooltip_text = "Записать это исполнение на объект, который вы открыли из игры, и закрыть Library. Закрытие без этой кнопки объект не меняет"
	_apply_btn.pressed.connect(_on_apply_pressed.bind(false))
	box.add_child(_apply_btn)
	_apply_all_btn = Button.new()
	_apply_all_btn.text = "Применить ко всем однотипным (%d)" % edit_same_type_count
	_apply_all_btn.disabled = true
	_apply_all_btn.tooltip_text = "Записать это исполнение на все объекты этой модели, которые стоят в игре (включая открытый). Прежнее исполнение у них заменится"
	_apply_all_btn.pressed.connect(func() -> void: _confirm_all.popup_centered())
	box.add_child(_apply_all_btn)
	_confirm_all = ConfirmationDialog.new()
	_confirm_all.title = "Применить ко всем однотипным"
	_confirm_all.dialog_text = "Исполнение будет записано на все объекты этой модели в игре (%d). Прежнее исполнение у них заменится. Продолжить?" % edit_same_type_count
	_confirm_all.confirmed.connect(_on_apply_pressed.bind(true))
	add_child(_confirm_all)


## Кнопки правки доступны, пока показана модель, с которой экран открыт, и она загружена
func _update_apply_buttons() -> void:
	if _apply_btn == null:
		return
	var ok := edit_setting != null and _current == edit_setting and _subject_ready and not catalog.is_locked(edit_setting.get_key())
	_apply_btn.disabled = not ok
	_apply_all_btn.disabled = not ok


func _on_apply_pressed(all_of_type: bool) -> void:
	if edit_setting == null or _current != edit_setting or not _subject_ready:
		return
	var v := await _game_variant()
	apply_requested.emit(v, all_of_type)


func _on_place_pressed() -> void:
	if _current == null or not _subject_ready or catalog.is_locked(_current.get_key()):
		return
	var v := await _game_variant()
	place_requested.emit(_current, v)


## Исполнение для игры: живой слой кисти уходит байтами PNG внутри; {} если исполнение простое (вид модели по умолчанию).
## Для «В игру» и «Применить к вагону»
func _game_variant() -> Dictionary:
	var v := variant.to_dict()
	var pv: Dictionary = v["paint"]
	var eng := paint_engine
	if eng != null and eng.is_built:
		# живой слой кисти уходит в игру байтами PNG внутри исполнения
		await eng.wait_idle()
		PaintData.remove_texture_layer(pv, PaintData.TEXTURE_LAYER_ID)
		if not eng.is_empty():
			PaintData.set_texture_layer(pv, PaintData.TEXTURE_LAYER_ID, str(eng.target.name), eng.res, "", eng.to_png(), eng.mesh_names())
	elif PaintData.has_texture_layers(pv):
		v = VariantIO.embed_layers(v, variant.id)   # сохранённый слой: PNG из файла
	if ModelVariant.is_plain(v):
		v = {}          # без покраски и без надписей в игру уходит пустой словарь (вид модели по умолчанию)
	if workspace != null:
		workspace.extend_variant(v)   # XX claude-library L8: здание из генератора
	return v


# ==========================================
# ОБЛАСТИ И ПРАВИЛА
# ==========================================

func _set_workspace(ws: LibraryWorkspace) -> void:
	if workspace != null:
		workspace.exit()
		_right_box.remove_child(workspace)
		workspace.queue_free()
	workspace = ws
	workspace.setup(self)
	workspace.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_right_box.add_child(workspace)
	workspace.enter()


## Вкладка области. Если у текущей области несохранённая работа, она может не пустить
func _on_tab(id: StringName) -> void:
	if workspace != null and workspace.id == id:
		return
	if workspace != null and not workspace.can_leave():
		(_tab_buttons[workspace.id] as Button).button_pressed = true
		return
	var ws: LibraryWorkspace
	match id:
		&"paint":
			ws = Paint.new()
		&"building":
			ws = Building.new()
		_:
			ws = Overview.new()
	_set_workspace(ws)
	if _current != null and _subject_ready:
		ws.on_subject(_current, _last_info, _last_ms)


func _on_cycle_rules() -> void:
	rules.cycle_debug()
	_rules_label.text = "Правила: " + rules.label()
	profile.rules = rules.to_dict()
	VariantIO.save_profile(profile)
	# Замки и силуэт зависят от правил: перекрасить список и перезагрузить объект
	catalog.refresh_locks()
	if _current != null:
		var cur := _current
		_current = null
		_show_object(cur, true)
