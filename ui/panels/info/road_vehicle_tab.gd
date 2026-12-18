class_name InfoRoadVehicleTab extends InfoTab

# XX claude-car CS4g (новый файл)
###########################
## Блок «Машина» во вкладке «Настройки» (ATTN_28, CS4g)
###########################
## Встроен в InfoSettingsTab (embed), создаётся кодом. У машины с C_RoadVehicle: состояние, скорость и флаги-магниты. Флаги по умолчанию из паспорта (CarConfig.flags),
## здесь их можно назначить своей машине (bus1, bus2 и так далее): сенсор ловит машину по флагу, который записан в его настройках, и передаёт сигнал в свою группу.

var _info: Label
var _flags: LineEdit
var _hint: Label
var _syncing := false


func _setup() -> void:
	var box := make_page("Машина")
	block_heading(box, "Машина (Car System)")
	_info = Label.new()
	_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_info.custom_minimum_size = Vector2(120, 0)
	box.add_child(_info)
	var row := HBoxContainer.new()
	var lab := Label.new()
	lab.text = "Флаги"
	row.add_child(lab)
	_flags = LineEdit.new()
	_flags.custom_minimum_size.x = 140.0
	_flags.text_submitted.connect(_on_flags_submitted)
	_flags.focus_exited.connect(_on_flags_exited)
	row.add_child(_flags)
	box.add_child(row)
	_hint = Label.new()
	_hint.theme_type_variation = &"LabelDim"
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hint.custom_minimum_size = Vector2(120, 0)
	box.add_child(_hint)
	var reset := Button.new()
	reset.text = "Флаги как в паспорте"
	reset.pressed.connect(_on_reset_pressed)
	box.add_child(reset)


func can_show(entity: Entity) -> bool:
	return entity != null and not entity.has_comp(C_Ghost) and entity.has_comp(C_RoadVehicle)


func _veh() -> C_RoadVehicle:
	return target.get_comp(C_RoadVehicle) as C_RoadVehicle if target != null else null


func _on_bind() -> void:
	_sync_flags()
	refresh()


func refresh() -> void:
	var v := _veh()
	if v == null:
		return
	var mode_text := "едет"
	match v.mode:
		C_RoadVehicle.Mode.OFF_ROAD:
			mode_text = "не на дороге"
		C_RoadVehicle.Mode.HALTED:
			mode_text = "стоит" + (" (держит навес)" if v.halt_reason == &"control" else " (конец дороги)")
		C_RoadVehicle.Mode.CRASHED:
			mode_text = "авария"
		C_RoadVehicle.Mode.FREE:
			mode_text = "съехала с дороги, едет от мотора" if v.motor_on() else "съехала с дороги, мотор отключён"
	var text := "%s, скорость %.1f ю/с" % [mode_text, v.speed]
	if not v.motor_on():
		text += "\nМотор отключён: %s" % ("защита" if v.motor_cut == &"protection" else String(v.motor_cut))
	elif v.mode == C_RoadVehicle.Mode.CRASHED or (v.mode == C_RoadVehicle.Mode.FREE and v.speed < 0.1):
		text += "\nМотор тянет, колёса буксуют"
	if v.mode == C_RoadVehicle.Mode.DRIVING and not v.why.is_empty():   # S1: что сейчас ограничивает скорость (-: нет ограничения)
		var parts: PackedStringArray = []
		for k in ["curve", "follow", "merge", "control", "ahead"]:
			var w := float(v.why.get(k, -1.0))
			parts.append("%s %s" % [k, "-" if w < 0.0 else "%.1f" % w])
		text += "\nОграничения: " + " ".join(parts)
		var by := String(v.why.get("by", ""))   # C2: какое ограничение сработало (минимум)
		if by != "":
			text += "\nОграничивает: %s (%s)" % [by, String(v.why.get("kind", ""))]
	if not v.crash.is_empty():
		text += "\n" + v.crash_text()
	_info.text = text


## Поле флагов показывает действующие флаги, подсказка говорит, откуда они
func _sync_flags() -> void:
	var v := _veh()
	if v == null:
		return
	_syncing = true
	var names: PackedStringArray = []
	for f in v.flags():
		names.append(String(f))
	_flags.text = ", ".join(names)
	var cf := CarConfig.from_entity(v.entity)
	var passport: PackedStringArray = []
	if cf != null:
		for f in cf.flags:
			passport.append(String(f))
	_flags.placeholder_text = "без флага"
	_hint.text = "Флаги назначены в игре. В паспорте: %s" % (", ".join(passport) if not passport.is_empty() else "нет") if v.has_custom_flags() \
			else "Флаги из паспорта. Впишите свои через запятую (bus1, bus2): они заменят паспортные, пусто значит без флага"
	_syncing = false


func _apply(text: String) -> void:
	var v := _veh()
	if _syncing or v == null:
		return
	v.set_custom_flags(C_RoadVehicle.parse_flags(text))
	_sync_flags()


func _on_flags_submitted(text: String) -> void:
	_apply(text)


func _on_flags_exited() -> void:
	var v := _veh()
	if v == null:
		return
	# Фокус ушёл без правки не должен превращать паспортные флаги в назначенные
	var shown: PackedStringArray = []
	for f in v.flags():
		shown.append(String(f))
	if _flags.text.strip_edges() != ", ".join(shown):
		_apply(_flags.text)


func _on_reset_pressed() -> void:
	var v := _veh()
	if v == null:
		return
	v.clear_custom_flags()
	_sync_flags()
