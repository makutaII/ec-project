class_name SelectTool extends Node

##########################
## Выбор и Ховер объектов
##########################

var controller: ToolController
var hovered_entity: Entity
var selected_entity: Entity

# Флаги для инпута

var clicked_entity: Entity = null

var lmb_start_pos := Vector2.ZERO
var rmb_start_pos := Vector2.ZERO

# флаги точек флекс-трака
var lmb_consumed := false   # нажатие забрал компонент (ручка / добавление изгиба)
var rmb_consumed := false
var handle_dragging := false

# XX claude-switch: выделение рамкой. Шаг 1: выбрать группу (по категориям) и удалить. Режимы Build, «горки» и Operate (блоки и провода, XX claude-wire W9e)
const MARQUEE_MIN_PX := 8.0   # рамка начинается, когда мышь ушла дальше этого от точки нажатия
var _group := GroupSelection.new()
var _marquee_armed := false   # ЛКМ нажата на пустом месте (или с Ctrl): может начаться рамка
var _marquee_active := false  # рамка тянется
var _marquee_start := Vector2.ZERO
var _marquee_additive := false   # рамка с Shift: добавляет к группе
var _shift_press := false        # ЛКМ нажата с Shift (Build): клик переключает объект в группе, драг добавляет рамкой
var _shift_click: Entity         # объект под курсором в момент нажатия с Shift (null: пустое место)
var _group_drag_candidate: Entity   # член группы под курсором в момент нажатия (без Shift/Ctrl): драг потащит всю группу
const GROUP_MOVABLE: Array[StringName] = [&"track", &"road", &"building", &"coaster_track"]   # категории, которые группа умеет двигать (coaster_track: XX claude-coaster, road: XX claude-car CS1)
var _group_layer: CanvasLayer
var _marquee: MarqueeOverlay
var _tooltip: GroupSelectionPanel
# XX claude-table T2: сообщения подмакетника (отказ убрать секцию, высота стола) наверху экрана
var _note: Label
var _note_gen := 0

func _ready() -> void:
	_ensure_group_ui()
	LYM.notice.connect(_show_note)


func enter():

	if selected_entity and controller.to_drag:
		#INFO ДЕРГАЕМ ПАНЕЛЬ!
		controller.publish_selection(selected_entity)
		controller.to_drag = false
		_start_drag(selected_entity)

		




func process_tick(_delta):
	_kick_tick(_delta)
	if handle_dragging and selected_entity:
		selected_entity.send_event("on_handle_drag", controller.get_mouse_ray_vec())
	else:
		_update_hover()
		_update_handle_hover()   # XX claude-coaster C9.3
		_update_wire_hover()     # XX claude-wire W9g: клемма и свободный конец провода подсвечиваются и без кнопки «Провод»



func handle_input(event: InputEvent):
	# U10: Esc снимает выбор и группу (окна забирают Esc раньше, в своём _input)
	if Actions.pressed(event, &"cancel"):
		if selected_entity != null or not _group.members.is_empty():
			_clear_selection()
			get_viewport().set_input_as_handled()
		return
	# XX claude-table T2: в режиме «Секции» R/F (Shift, PgUp/PgDn) меняют высоту стола
	if Global.current_mode == &'sections':
		var n := ElevationInput.step_from_event(event)
		if n != 0:
			LYM.step_height(n)
			return
	# --- ПКМ: Обработка (Отмена vs Камера) ---
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT:
		if event.pressed:
			rmb_start_pos = event.position
			rmb_consumed = _try_handle_remove()
		else:
			if rmb_consumed:
				rmb_consumed = false
				return
			if rmb_start_pos.distance_to(event.position) < 5:
				_clear_selection()
		return

	# --- ЛКМ: Нажатие ---
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			lmb_start_pos = event.position
			lmb_consumed = _try_start_wire() or _try_press_lever() or _try_handle_press()   # XX claude-wire W9d: клемма; XX claude-switch: рычаг стрелки
			if lmb_consumed:
				return
			clicked_entity = _get_entity_under_mouse()
			# XX claude-switch: рамка начинается на пустом месте, с зажатым Ctrl (поверх объектов и листов террейна) или с Shift.
			# Shift: клик без драга переключает объект в группе, драг добавляет объекты рамки к группе
			_marquee_armed = false
			_marquee_active = false
			_marquee_additive = false
			_shift_press = false
			_shift_click = null
			_group_drag_candidate = null
			var in_build: bool = Global.current_mode == &'build' or Global.current_mode == &'coaster'   # XX claude-coaster: рамка и группа и в режиме «горки»
			var in_group: bool = in_build or Global.current_mode == &'operate'   # XX claude-wire W9e: рамка и в Operate (блоки и провода), группу там не двигают
			var shift: bool = in_group and Actions.shift()
			# Нажатие на члене группы без модификаторов: группа остается, драг потащит ее всю, клик без драга выберет только его.
			# Рамку при этом не взводим: иначе она начнется на 8 px, раньше драга на 10 px, и снимет группу
			if in_build and clicked_entity != null and not shift and not Actions.ctrl() and _group.has_member(clicked_entity):
				_group_drag_candidate = clicked_entity
				clicked_entity = null
			if in_group and _group_drag_candidate == null and (clicked_entity == null or shift or Actions.ctrl()):
				_marquee_armed = true
				_marquee_start = event.position
				if shift:
					_shift_press = true
					_marquee_additive = true
					_shift_click = clicked_entity
					clicked_entity = null
				elif Actions.ctrl():
					clicked_entity = null   # Ctrl+ЛКМ только рамка, объект под курсором не выбираем
			if clicked_entity:
				set_selection(clicked_entity)
		else:
			# XX claude-switch: рамка отпущена, собираем группу
			if _marquee_active:
				_finish_marquee(event.position)
				_marquee_armed = false
				_marquee_active = false
				_shift_press = false
				_shift_click = null
				clicked_entity = null
				return
			_marquee_armed = false
			if _group_drag_candidate != null:
				# Клик без драга по члену группы: выбираем только его
				var one := _group_drag_candidate
				_group_drag_candidate = null
				if is_instance_valid(one):
					set_selection(one)
				clicked_entity = null
				return
			if _shift_press:
				# Shift+клик без драга: переключить объект в группе (по пустому месту ничего не меняет)
				_shift_press = false
				if _shift_click != null and is_instance_valid(_shift_click):
					_toggle_in_group(_shift_click)
				_shift_click = null
				clicked_entity = null
				return
			if lmb_consumed:
				if handle_dragging and selected_entity:
					selected_entity.send_event("on_handle_released", {})
				handle_dragging = false
				lmb_consumed = false
				return
			if not clicked_entity and lmb_start_pos.distance_to(event.position) < 5:
				_clear_selection()
			clicked_entity = null

	# XX claude-switch: рамка тянется
	if event is InputEventMouseMotion and _marquee_armed and Input.is_action_pressed("lmb"):
		if not _marquee_active and _marquee_start.distance_to(event.position) > MARQUEE_MIN_PX:
			_marquee_active = true
			clicked_entity = null
			if _marquee_additive:
				_seed_group_from_single()   # Shift: одиночный выбор входит в группу
			else:
				_clear_selection()   # группа заменяет одиночный выбор
		if _marquee_active:
			_marquee.set_rect(Rect2(_marquee_start, Vector2.ZERO).expand(event.position))

	# XX claude-switch: протащили член группы: двигаем всю группу
	if event is InputEventMouseMotion and Input.is_action_pressed("lmb") and _group_drag_candidate != null:
		if lmb_start_pos.distance_to(event.position) > 10:
			var leader := _group_drag_candidate
			_group_drag_candidate = null
			if is_instance_valid(leader):
				_start_group_drag(leader)
			return

	# --- ЛКМ: Движение (Переход в Драг) ---
	if event is InputEventMouseMotion and Input.is_action_pressed("lmb"):
		if clicked_entity and clicked_entity == selected_entity and Global.current_mode != &'sections':   # XX claude-table T2: секции не таскаем, их ставит TableTool
			# Если протащили достаточно далеко — включаем инструмент перетаскивания
			if lmb_start_pos.distance_to(event.position) > 10:
				_start_drag(clicked_entity)
				clicked_entity = null

	# XX claude-switch: Del удаляет группу, выбранную рамкой, а без группы выбранный объект.
	# По событию клавиши (Actions.pressed), а не опросом Input.is_action_just_pressed: опрос был истинен на любом событии кадра,
	# в том числе на движении мыши, и срабатывал, когда Del уже забрал LineEdit, а также на Shift+Del и Ctrl+Del
	if Actions.pressed(event, &"delete"):
		_delete_selection()
		return
	# XX claude-terra 13.2 B6: B - автонасыпь под выбранным траком и цепочкой за ним (только Build)
	if selected_entity and Actions.pressed(event, &"embankment_toggle") \
			and Global.current_mode == &'build' and selected_entity.has_comp(C_Path):
		Embankment.build(selected_entity, controller)

	# XX claude-terra 13.14 H5b: N - зафиксировать автоложе выбранного трака в поле; Ctrl+Z отменяет фиксацию, пока она последняя правка поля
	if selected_entity and Actions.pressed(event, &"bed_fix") and selected_entity.has_comp(C_Path):
		Embankment.bake_bed(selected_entity)
		return
	# Ctrl+Z в выборе отменяет только фиксацию ложа; нет такой правки: тост «Нечего отменять» (в секциях отмену ведёт TableTool)
	if Global.current_mode != &'sections' and Actions.pressed(event, &"tool_undo"):
		if TGM.field_bake_undo():
			if selected_entity:
				Embankment.say("Фиксация отменена", true)
		else:
			Toasts.nothing_to_undo()
		return

		
	# XX claude-terra T6: тоннельный флаг выбранного трака (у не-траков события никто не слушает)
	if selected_entity and Actions.pressed(event, &"tunnel_toggle"):
		selected_entity.send_event("on_tunnel_toggle", {})
	# XX claude-terra 13.13 K5: стиль портала (у не-тоннельных траков события никто не слушает)
	if selected_entity and Actions.pressed(event, &"tunnel_portal"):
		selected_entity.send_event("on_portal_cycle", {})

	# XX claude-coaster C8.3: крен свободного конца выбранного flex
	if selected_entity and selected_entity.has_comp(C_FlexShape):
		if Actions.pressed(event, &"flex_roll_up"):
			selected_entity.send_event("on_roll_input", {"steps": 1})
		elif Actions.pressed(event, &"flex_roll_down"):
			selected_entity.send_event("on_roll_input", {"steps": -1})
	# Пинок вагона PgUp (вперёд носом) и PgDn (назад). Нажатие короткое: сила 10 при отпускании, зажатие: сильнее (KickCharge)
	if selected_entity and selected_entity.has_comp(C_Chassis):
		if Actions.pressed(event, &"wagon_kick_fwd"):
			_kick_start(true)
		elif Actions.pressed(event, &"wagon_kick_back"):
			_kick_start(false)



## ---- Пинок с зарядкой (PgUp, PgDn) ----
## Клавиша зажата: сила растёт (подсказка у курсора, InfoTips), отпущена: пинок. Параметры берёт KickCharge, вагон может
## переопределить их событием on_kick_params (C_RideCar). Отпускание читаем опросом Input в тике: не теряется,
## если окно потеряло фокус
var _kick_entity: Entity = null
var _kick_forward := true
var _kick_t := 0.0
var _kick_params := {}


func _kick_start(forward: bool) -> void:
	if _kick_entity != null:
		return
	_kick_entity = selected_entity
	_kick_forward = forward
	_kick_t = 0.0
	_kick_params = KickCharge.defaults()
	_kick_entity.send_event("on_kick_params", _kick_params)
	# Зажатие не должно пинать слабее короткого нажатия: рост силы начинается не ниже short_power
	_kick_params.power_min = maxf(float(_kick_params.power_min), float(_kick_params.short_power))


func _kick_tick(delta: float) -> void:
	if _kick_entity == null:
		return
	if not is_instance_valid(_kick_entity) or _kick_entity != selected_entity:
		_kick_cancel()   # выбор сменился или вагон удалён: пинка нет
		return
	_kick_t += delta
	var key := &"wagon_kick_fwd" if _kick_forward else &"wagon_kick_back"
	if Input.is_action_pressed(key):
		if _kick_t >= float(_kick_params.hold_min):
			InfoTips.show_lines(self, [InfoTips.title(KickCharge.label_text(_kick_forward, KickCharge.power_at(_kick_t, _kick_params)))])
		return
	var power := KickCharge.power_at(_kick_t, _kick_params)
	var e := _kick_entity
	_kick_cancel()
	e.send_event("on_train_kicked", {"power_kick": power if _kick_forward else -power})


func _kick_cancel() -> void:
	_kick_entity = null
	_kick_t = 0.0
	InfoTips.clear(self)


## Del: группа, выбранная рамкой, иначе одиночный выбор. Группа проверяется первой и только по живым членам (GroupSelection.clear
## чистит members), поэтому после клика по другому объекту Del удаляет именно его, а не прежнюю рамку
func _delete_selection() -> void:
	if _ride_locked():   # XX claude-coaster C9
		return
	if not _group.members.is_empty():
		_delete_group()
	elif selected_entity != null and is_instance_valid(selected_entity):
		_delete_single(selected_entity)


func _delete_group() -> void:
	if _ride_locked():   # XX claude-coaster C9
		return
	var removed := 0
	for e in _group.take_members():
		if e.is_queued_for_deletion():
			continue   # уже ушел вместе с вечной группой соседа
		_kill_entity(e)
		removed += 1
	if removed > 0:
		_show_note("Удалено объектов: %d" % removed)


func _delete_single(e: Entity) -> void:
	_kill_entity(e)
	# kill_me может отказать (секция с объектами на ней, LYM.notice скажет почему): тогда выбор остается как был
	if e.is_queued_for_deletion():
		selected_entity = null
		Hints.set_context(&"selected", false)
		Hints.set_context(&"switch", false)
		#INFO ДЕРГАЕМ ПАНЕЛЬ!
		controller.publish_selection(null)


## Убрать объект. Вечная группа (паровоз с тендером, секции) уходит целиком, как при одиночном Del
func _kill_entity(e: Entity) -> void:
	var coupler := e.get_comp(C_Coupler) as C_Coupler
	if coupler != null:
		for member in coupler.get_permanent_group():
			if member != e and is_instance_valid(member):
				member.kill_me()
	e.kill_me()   # entity сама почистит за собой


## XX claude-table T1b: что можно выбрать в текущем режиме. Секции стола (ящики) выбираются только в режиме «Секции»,
## а в нём не выбирается ничего, кроме секций. В остальных режимах секция для выбора и рамки не существует
func _is_pickable(e: Entity) -> bool:
	if e == null:
		return false
	# XX claude-wire W3, W9c: пока вид Operate не по умолчанию (WiringView), выбираются только видимые пульты, блоки и провода
	if LYM.wiring_active:
		return e.is_visible_in_tree() and (e.has_comp(C_PowerSource) or e.has_comp(C_PowerDevice) or e.has_comp(C_Wire))
	return e.has_comp(C_TableSection) == (Global.current_mode == &'sections')


## Смена режима (зовёт ToolController): выбор и ховер, которых в новом режиме быть не может, снимаются
func on_mode_changed() -> void:
	if selected_entity != null and (not is_instance_valid(selected_entity) or not _is_pickable(selected_entity)):
		_clear_selection()
	if hovered_entity != null and (not is_instance_valid(hovered_entity) or not _is_pickable(hovered_entity)):
		if is_instance_valid(hovered_entity):
			hovered_entity.remove_component(C_Hovered)
		hovered_entity = null


func _get_entity_under_mouse() -> Entity:
	# Слой земли(1), траков(3), трейна(5), селектеда(11)- 11 это гост!
	
	#var hit = controller.get_mouse_ray((1 << 0) | (1 << 2) |(1 << 4)| (1 << 10)) 
	var hit = _pick_ray()
	if hit and hit.collider:
		var e = _find_entity(hit.collider)
		return e if _is_pickable(e) else null   # XX claude-table T1b: чужое под курсором это пустое место
	return null


## XX claude-terra 13.4. Луч выбора: как раньше, плюс вода. Трак и вагон выбираются сквозь воду;
## воду берём, если она ближе земли (стола, листа) под ней или земли нет
## Отладка наведения (Global.debug_mode): печатает, во что попал луч курсора и почему ховер есть или нет. Строка выводится
## только при смене попадания. Второй луч только по слоям вагонов и призраков показывает, не заслоняет ли объект другой
## коллайдер: если там объект, а в основном луче другой, то ховер перехватил он
var _dbg_hover_key := ""


func _debug_hover(over_ui: bool, result: Dictionary, new_hover) -> void:
	var trains: Dictionary = {} if over_ui else controller.get_mouse_ray(Global.active_layers(['trains', 'ghost']))
	var key := "%s|%s|%s|%s" % [over_ui, result.collider.get_instance_id() if result and result.collider else 0,
			trains.collider.get_instance_id() if trains and trains.collider else 0,
			new_hover.get_instance_id() if new_hover else 0]
	if key == _dbg_hover_key:
		return
	_dbg_hover_key = key
	var line := ""
	if over_ui:
		line = "курсор над UI"
	elif result.is_empty():
		line = "луч ничего не задел"
	else:
		line = _describe_hit(result)
		line += "; ховер=%s" % (str(new_hover.name) if new_hover else "нет")
		var ent = _find_entity(result.collider)
		if ent != null and new_hover == null:
			line += " (IHoverable=%s, выбираем в этом режиме=%s)" % [ent.has_comp(IHoverable), _is_pickable(ent)]
	line += " | только вагоны и призраки: %s" % (_describe_hit(trains) if not trains.is_empty() else "ничего")
	print("[Hover] " + line)


func _describe_hit(h: Dictionary) -> String:
	var c = h.collider
	var ent = _find_entity(c) if c is Node else null
	var layer: int = (c as CollisionObject3D).collision_layer if c is CollisionObject3D else -1
	var cam := get_viewport().get_camera_3d()
	return "%s (%s, слой %d) сущность %s, нормаль %s, расстояние %.1f" % [
		str((c as Node).name) if c is Node else str(c), c.get_class() if c is Object else "?", layer,
		str(ent.name) if ent else "нет", (h.normal as Vector3).snapped(Vector3.ONE * 0.1),
		h.position.distance_to(cam.global_position) if cam else 0.0]


func _pick_ray() -> Dictionary:
	# XX claude-wire W3, W9c: пока вид Operate не по умолчанию только слой power (пульты, блоки, провода, клеммы): плита, трак и вагон не заслоняют
	if LYM.wiring_active:
		return controller.get_mouse_ray(Global.active_layers(['power', 'ghost']))
	# XX claude-table T1b: в режиме «Секции» смотрим только плиту (вагон или трак на ней не заслоняют её)
	if Global.current_mode == &'sections':
		return controller.get_mouse_ray(Global.active_layers(['ground', 'ghost']))
	var hit: Dictionary = controller.get_mouse_ray(Global.active_layers(['ground','tracks','roads','cars','trains','ghost','power']))   # XX claude-car CS1: roads, CS2: cars
	if hit.is_empty():
		# get_mouse_ray отбрасывает боковые грани слоя ground (бок стола не поверхность для трека). Для выбора и ховера бок
		# пенопластового блока (C_TerrainLayer) годится: без этого блок наводился только по верхней грани
		var raw: Dictionary = controller.get_mouse_ray(Global.active_layers(['ground','tracks','roads','cars','trains','ghost','power']), true)
		if not raw.is_empty() and raw.collider is Node:
			var raw_entity = _find_entity(raw.collider)
			if raw_entity != null and raw_entity.has_comp(C_TerrainLayer):
				return raw
	if not hit.is_empty() and hit.collider is CollisionObject3D \
			and (hit.collider.collision_layer & Global.active_layers(['ground'])) == 0:
		return hit
	var w: Dictionary = controller.get_mouse_ray(Global.active_layers(['water']))
	if w.is_empty():
		return hit
	var cam := get_viewport().get_camera_3d()
	if hit.is_empty() or (cam != null and cam.global_position.distance_squared_to(w.position) < cam.global_position.distance_squared_to(hit.position)):
		return w
	return hit



func set_selection(entity_to_select: Entity):
	_group.clear()   # XX claude-switch: одиночный выбор заменяет группу

	if selected_entity == entity_to_select: return 
	if selected_entity: 
		# ⚡Сигнал в c_path или trainvisual о смене слоя
		selected_entity.send_event("on_select_layer", {'enabled':false})
		selected_entity.remove_component(C_Selected)
		#selected_entity = null # из старого, убрать? 
	selected_entity = entity_to_select
	Hints.set_context(&"selected", selected_entity != null)
	Hints.set_context(&"switch", selected_entity != null and selected_entity.has_comp(C_Switch))
	
	if selected_entity:
		selected_entity.add_component(C_Selected.new())
		# ⚡Сигнал в visual о смене слоя
		selected_entity.send_event("on_select_layer", {'enabled':true})
		
	#INFO ДЕРГАЕМ ПАНЕЛЬ!
	controller.publish_selection(selected_entity)




func _start_drag(target: Entity):
	if _ride_locked():   # XX claude-coaster C9
		return
	# XX claude-terra 13.13: лист с гипсовым бинтом не таскаем (краска привязана к миру, оболочка к ячейкам). Сначала снять бинт
	var tl := target.get_comp(C_TerrainLayer) as C_TerrainLayer
	if tl != null and tl.smooth > 0:
		_tooltip.set_note("Лист с гипсовым бинтом не сдвинуть. Снимите бинт (Гипсовый бинт, Ctrl+ЛКМ) и двигайте")
		return
	controller.drag_tool.target_entity = target
	controller.switch_tool(controller.drag_tool)



## XX claude-coaster C9: в «Заезде» режима Coaster драг и удаление закрыты (выбор и пинки остаются), подсказка в панели
func _ride_locked() -> bool:
	if not Coaster.build_locked():
		return false
	_tooltip.set_note("Идёт заезд: стройка закрыта. Вернитесь в «Строить»")
	return true


# ---- HOVER ---
func _update_hover():
	# (1 << 0) | (1 << 2) | (1 << 10)
	# Слои земля, трак, вагон
	# Курсор над панелью UI: объект за ней не подсвечиваем
	var result = {}
	var over_ui := UIPointer.is_over_ui(get_viewport())
	if not over_ui:
		result = _pick_ray()
	var new_hover = null
	

	# Наехали на сущность?
	if result and result.collider:
		var entity = _find_entity(result.collider)
		if entity and entity.has_comp(IHoverable) and _is_pickable(entity):
			new_hover = entity
			
	#if Global.debug_mode:
	#	_debug_hover(over_ui, result, new_hover)

	# Если Новый ховер не такой же как был, то делаем ховером новый
	if hovered_entity != new_hover:
		if hovered_entity: 
			hovered_entity.remove_component(C_Hovered)
		hovered_entity = new_hover
		if hovered_entity: 
			hovered_entity.add_component(C_Hovered.new())
	InfoTips.hover(hovered_entity if is_instance_valid(hovered_entity) else null)   # подсказка при наведении (U20a.5): задержку и показ ведет сервис



## XX claude-coaster C9.3: ручка или кольцо выбранного объекта под курсором подсвечиваются. Тул компонентов не знает: при смене
## объекта под курсором шлёт выбранному on_handle_hover {collider} (маска как у нажатия, _try_handle_press). Пока тянется ручка,
## подсветку держит сам компонент
var _hh_entity: Entity
var _hh_id := 0

func _update_handle_hover() -> void:
	if selected_entity == null or not is_instance_valid(selected_entity):
		_hh_entity = null
		_hh_id = 0
		return
	var col: Object = null
	if not UIPointer.is_over_ui(get_viewport()):
		var hit = controller.get_mouse_ray(Global.active_layers(['handles', 'tracks', 'ghost']))
		if not hit.is_empty():
			col = hit.collider
	var id := col.get_instance_id() if col != null else 0
	if selected_entity == _hh_entity and id == _hh_id:
		return
	_hh_entity = selected_entity
	_hh_id = id
	selected_entity.send_event("on_handle_hover", {"collider": col})


## Flex
## ЛКМ: ручка или Shift+клик по кривой выбранного flex. Тул компонентов не знает
func _try_handle_press() -> bool:
	if not selected_entity:
		return false
	# выбранный объект лежит на слое ghost (on_select_layer), поэтому ghost тоже в маске
	var hit = controller.get_mouse_ray(Global.active_layers(['handles', 'tracks', 'ghost']))
	if hit.is_empty():
		return false
	var data := {"collider": hit.collider, "position": hit.position,
			"shift": Actions.shift(), "consumed": false, "drag": false}
	selected_entity.send_event("on_pointer_pressed", data)
	handle_dragging = data.drag
	return data.consumed


## XX claude-switch. Рычаг стрелки (слой handles) работает без выделения: клик по рычагу перекладывает стрелку.
## Забираем нажатие, чтобы клик не выбрал и не потащил трак
## XX claude-wire W9d: клик по клемме в Operate начинает провод без кнопки «Провод»: включается WireTool, провод идёт от этой клеммы.
## Клемма важнее объекта под ней (пульта или блока). Когда провод кончится или его отменят, WireTool вернёт SelectTool
func _try_start_wire() -> bool:
	var wt: WireTool = controller.wire_tool
	var target := _wire_target()
	if target.is_empty():
		return false
	controller.switch_tool(wt)
	if controller.active_tool != wt:
		return false   # инструмент не включился (стройка закрыта в «Заезде»)
	if target.has("terminal"):
		wt.start_from_terminal(target["terminal"])
	else:
		wt.start_from_end(target["end"])   # свободный конец провода: продолжить провод
	return true


## XX claude-wire W9g: что под курсором для провода в Operate: {"terminal": PowerTerminal} или {"end": WireEnd}, иначе пусто.
## Скрытые (опция «Клеммы», вид Operate) мышь не ловит
func _wire_target() -> Dictionary:
	if Global.current_mode != &"operate" or controller.wire_tool == null or UIPointer.is_over_ui(get_viewport()):
		return {}
	var hit := controller.get_mouse_ray(Global.active_layers(["power"]))
	if hit.is_empty():
		return {}
	var c: Object = hit.get("collider")
	var t := c as PowerTerminal
	if t != null:
		return {"terminal": t} if t.is_shown() else {}
	var h := c as WireEnd
	if h != null:
		return {"end": h}
	return {}


var _wire_hover_t: PowerTerminal
var _wire_hover_end: WireEnd


## Жёлтая подсветка клеммы или свободного конца под курсором в Operate, как у инструмента «Провод»: клик начнёт провод
func _update_wire_hover() -> void:
	var target := _wire_target()
	var t: PowerTerminal = target.get("terminal")
	var h: WireEnd = target.get("end")
	if t != _wire_hover_t:
		if is_instance_valid(_wire_hover_t):
			_wire_hover_t.set_highlight(false)
		_wire_hover_t = t
		if t != null:
			t.set_highlight(true)
	if h != _wire_hover_end:
		if is_instance_valid(_wire_hover_end):
			_wire_hover_end.set_highlight(false)
		_wire_hover_end = h
		if h != null:
			h.set_highlight(true)


func _clear_wire_hover() -> void:
	if is_instance_valid(_wire_hover_t):
		_wire_hover_t.set_highlight(false)
	if is_instance_valid(_wire_hover_end):
		_wire_hover_end.set_highlight(false)
	_wire_hover_t = null
	_wire_hover_end = null


func _try_press_lever() -> bool:
	if Global.current_mode == &'sections':
		return false   # XX claude-table T1b: в режиме «Секции» рычаги и ручки не работают
	var hit = controller.get_mouse_ray(Global.active_layers(['handles']))
	if hit.is_empty():
		return false
	var e = _find_entity(hit.collider)
	if e == null or not (e.has_comp(C_Switch) or e.has_comp(C_PowerSource) or e.has_comp(C_PowerDevice) or e.has_comp(C_RoadDevices)):   # XX claude-car CS4a: лампа стоп-секции и парковки   # D4, D5: ручки и кнопки пульта, тумблеры коммутаторов
		return false
	var data := {"collider": hit.collider, "consumed": false, "drag": false, "ray": controller.get_mouse_ray_vec()}
	e.send_event("on_lever_pressed", data)
	# Ручка пульта тянется мышью: выбираем пульт и ведем ручку через on_handle_drag, как ручку flex
	if data.consumed and data.drag:
		set_selection(e)
		handle_dragging = true
	return data.consumed


func _try_handle_remove() -> bool:
	if not selected_entity:
		return false
	var hit = controller.get_mouse_ray(Global.active_layers(['handles']))
	if hit.is_empty():
		return false
	var data := {"collider": hit.collider, "consumed": false}
	selected_entity.send_event("on_handle_remove", data)
	return data.consumed
	
	


# Снимает селекшн при лкм пкм без драга
func _clear_selection():
	_group.clear()   # XX claude-switch: снимаем и группу
	_clear_single_selection()


## XX claude-switch: снять только одиночный выбор, группу не трогаем (Shift добавляет к выбору)
func _clear_single_selection():
	if selected_entity: 
		selected_entity.remove_component(C_Selected)
		# ⚡Сигнал в visual о смене слоя
		selected_entity.send_event("on_select_layer", {'enabled':false})
	selected_entity = null
	Hints.set_context(&"selected", false)
	Hints.set_context(&"switch", false)
	
	#INFO ОЧИЩАЕМ ПАНЕЛЬ! +
	controller.publish_selection(null)



func _find_entity(node):
	var curr = node
	while curr:
		if curr is Entity: return curr
		curr = curr.get_parent()
	return null



## XX claude-switch: снять группу и рамку (смена режима)
func clear_group() -> void:
	_group.clear()
	_marquee_armed = false
	_marquee_active = false
	if _marquee != null:
		_marquee.set_rect(Rect2())


# при выходе из селекта чистим 
func exit(_to_drag : bool = false):
	_clear_wire_hover()
	# XX claude-switch: рамка и группа при выходе из выбора снимаются (в драг группа уходит с инструментом, ее тащат)
	if not _to_drag:
		_group.clear()
	_group_drag_candidate = null
	_marquee_armed = false
	_marquee_active = false
	_marquee.set_rect(Rect2())
	
	if selected_entity: 
		selected_entity.remove_component(C_Hovered)
		if !_to_drag: # если выход не в драг, то убираем селект полностью
			_clear_selection()
			#INFO Очищаем панель
			controller.publish_selection(null) 
		
	if hovered_entity:
		if is_instance_valid(hovered_entity):
			hovered_entity.remove_component(C_Hovered)
		hovered_entity = null
	InfoTips.hover(null)
	
	handle_dragging = false


# ==========================================
# XX claude-switch. Выделение рамкой: интерфейс и обработчики
# ==========================================

## Рамка и панель сводки живут в своем CanvasLayer (ниже слоя подсказок Hints = 10)
func _ensure_group_ui() -> void:
	if _group_layer != null:
		return
	_group_layer = CanvasLayer.new()
	_group_layer.name = "GroupSelectionLayer"
	_group_layer.layer = 5
	add_child(_group_layer)
	_marquee = MarqueeOverlay.new()
	_group_layer.add_child(_marquee)
	_tooltip = GroupSelectionPanel.new()
	_group_layer.add_child(_tooltip)
	_note = Label.new()
	_note.name = "LayoutNote"
	_note.visible = false
	_note.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_note.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_note.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_note.position.y = 70.0
	_note.add_theme_font_size_override("font_size", 20)
	_note.add_theme_color_override("font_color", Color(1.0, 0.9, 0.5))
	_note.add_theme_color_override("font_outline_color", Color.BLACK)
	_note.add_theme_constant_override("outline_size", 8)
	_group_layer.add_child(_note)
	_tooltip.category_toggled.connect(func(cat: StringName, on: bool): _group.set_category_enabled(cat, on))
	_tooltip.delete_pressed.connect(_delete_group)
	_group.changed.connect(_on_group_changed)
	_on_group_changed()


## Сообщение подмакетника наверху экрана на 3 секунды
func _show_note(text: String) -> void:
	_ensure_group_ui()
	_note.text = text
	_note.visible = true
	_note_gen += 1
	var gen := _note_gen
	await get_tree().create_timer(3.0).timeout
	if gen == _note_gen and is_instance_valid(_note):
		_note.visible = false


func _on_group_changed() -> void:
	_tooltip.set_state(_group.members.size(), _group.counts(), _group.enabled)
	_tooltip.visible = not _group.candidates.is_empty()
	Hints.set_context(&"group", not _group.candidates.is_empty())


func _finish_marquee(end_pos: Vector2) -> void:
	var rect := Rect2(_marquee_start, Vector2.ZERO).expand(end_pos)
	_marquee.set_rect(Rect2())
	_group.select_in_rect(rect, controller.entities_root, get_viewport().get_camera_3d(), _marquee_additive)


## Shift+клик: объект в группе убирается, не в группе добавляется. Если выбран один объект, он входит в группу
## (Shift+клик по самому выбранному снимает выбор)
func _toggle_in_group(e: Entity) -> void:
	if e == null or e.has_comp(C_Ghost):
		return
	if _group.has_member(e):
		_group.remove_entity(e)
		return
	if e == selected_entity and _group.candidates.is_empty():
		_clear_single_selection()
		return
	_seed_group_from_single()
	_group.add_entity(e)


## Одиночный выбор становится первым членом группы (Shift при выбранном объекте). Объект не из выбираемых категорий просто снимается
func _seed_group_from_single() -> void:
	if selected_entity == null:
		return
	var e := selected_entity
	_clear_single_selection()
	_group.add_entity(e)


## Групповой драг: лидер (тот, за кого взялись) тащится обычным драгом, остальные члены следуют за его позой (DragTool.sel_group).
## Двигаем только траки и домики: вагоны и террейн имеют собственную логику драга (физика, сетка листов), жестко вести их за лидером пока нельзя.
## Если такие объекты включены в группу, перемещение отклоняется с подсказкой в панели: снимите галки категорий.
func _start_group_drag(leader: Entity) -> void:
	for e in _group.members:
		if is_instance_valid(e) and not GROUP_MOVABLE.has(GroupSelection.category_of(e)):
			_tooltip.set_note("Двигать группу можно, если в ней только траки и домики. Снимите галки остальных категорий.")
			return
	_tooltip.set_note("")
	controller.drag_tool.sel_group.assign(_group.members)   # assign, а не присваивание: типизированный Array[Entity]
	_start_drag(leader)
