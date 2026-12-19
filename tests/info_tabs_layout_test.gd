extends Node

# XX claude-ui W10n (новый файл)
## ATTN_23 W10n и дальше: раскладка вкладок инфопанели по принятой таблице (§23.12.6, «Раскладка вкладок»).
## Запуск: открыть tests/info_tabs_layout_test.tscn и нажать F6. Результат в Output: во всех строках OK, в конце ИТОГ: OK.
## Создаёт по образцовому объекту каждой группы, показывает его настоящей InfoPanel и проверяет, какие вкладки и блоки видны.
## Дополняется по шагам W10n, W10o, W10p. Заодно проверяет действия блока «Питание трака» (клип, датчик, изостыки) и сброс защиты шины контроллера дорог.

var _bad := 0
var _panel: InfoPanel
var _factory := EntityFactory.new()


func check(label: String, cond: bool, detail: String = "") -> void:
	if not cond:
		_bad += 1
	print("  %s %s %s" % ["OK " if cond else "ОШИБКА", label, detail])


func _ready() -> void:
	print("### info_tabs_layout_test")
	PGM.reset_state()
	_panel = (load("res://ui/panels/info_panel.tscn") as PackedScene).instantiate() as InfoPanel
	add_child(_panel)
	await get_tree().process_frame

	print("== W10n. Рельсовые траки и стрелки")
	for key in ["track.straight.g15", "track.special.buffer_stop", "track.junction.crossing", "track.special.flex_01"]:
		var entity := await _show(key)
		check("%s: вкладка «Настройки», в ней «Питание трака»" % key, _tabs().has("Настройки") and _blocks() == ["InfoTrackPowerTab"], str(_blocks()))
		check("%s: «Сеть» только читается" % key, _power_editable().is_empty(), str(_power_editable()))
		await _hide(entity)
	var sw := await _show("track.junction.switch_l")
	check("стрелка: блоки «Питание трака» и «Стрелка»", _blocks() == ["InfoTrackPowerTab", "InfoSwitchTab"], str(_blocks()))
	await _hide(sw)
	var road := await _show("road.straight.road2_s20")
	check("дорога: блока «Питание трака» нет, «Сети» нет", not _blocks().has("InfoTrackPowerTab") and not _tabs().has("Сеть"), str(_blocks()))
	await _hide(road)
	var loco := await _show("train.loco.loco_01")
	check("локомотив: «Сеть» есть, «Настройки» нет", _tabs().has("Сеть") and not _tabs().has("Настройки"), str(_tabs()))
	await _hide(loco)

	print("== W10n. Действия блока «Питание трака»")
	var track := await _show("track.straight.g15")
	var block := _block(InfoTrackPowerTab) as InfoTrackPowerTab
	check("блок найден", block != null)
	if block != null:
		block._clip.button_pressed = true
		await get_tree().process_frame
		check("клипса включена: на траке клип", track.has_comp(C_PowerClip) and block._contour.disabled == false)
		block._clip.button_pressed = false
		await get_tree().process_frame
		check("клипса выключена: клипа нет, номер недоступен", not track.has_comp(C_PowerClip) and block._contour.disabled)
		block._sensor_box.button_pressed = true
		await get_tree().process_frame
		check("датчик занятости включён", track.has_comp(C_OccupancySensor))
		block._sensor_box.button_pressed = false
		await get_tree().process_frame
		check("датчик занятости выключен", not track.has_comp(C_OccupancySensor))
		var sock := track.get_comp(C_Socket) as C_Socket
		check("чекбокс изостыка на каждый сокет", block._gap_boxes.size() == sock.sockets.size() and not block._gap_boxes.is_empty())
		block._gap_boxes[0].button_pressed = true
		check("изостык включён", sock.is_gap(0))
		block._gap_boxes[0].button_pressed = false
		check("изостык выключен", not sock.is_gap(0))
	await _hide(track)

	print("== W10o. Автодороги")
	var stop := await _show("road.special.road_busstop_l")
	check("остановка: блоки «Стрелка» и «Навесы», «Сеть» есть", _blocks() == ["InfoSwitchTab", "InfoRoadDevicesTab"] and _tabs().has("Сеть"), str(_blocks()))
	check("заголовки блоков без «(Car System)»", _heading(InfoRoadDevicesTab) == "Навесы" and _heading(InfoSwitchTab) == "Стрелка", _heading(InfoRoadDevicesTab))
	await _hide(stop)
	var fork := await _show("road.junction.road_fork_l")
	check("развилка: «Стрелка» и «Навесы», «Сети» нет", _blocks() == ["InfoSwitchTab", "InfoRoadDevicesTab"] and not _tabs().has("Сеть"), str(_blocks()))
	await _hide(fork)
	var car := await _show("road.passenger.car_blue")
	check("машина: блок «Машина»", _blocks() == ["InfoRoadVehicleTab"] and _heading(InfoRoadVehicleTab) == "Машина", str(_blocks()))
	await _hide(car)
	var ctl := await _show("dc_controller.3d.road_controller_01")
	check("контроллер дорог: один блок, «Коммутатора» нет", _blocks() == ["InfoRoadControllerTab"] and _heading(InfoRoadControllerTab) == "Контроллер дорог", str(_blocks()))
	check("у контроллера дорог «Сеть» есть, сброс защиты скрыт", _tabs().has("Сеть") and not _panel._power._reset_btn.visible)
	var road_ctl := ctl.get_comp(C_RoadController) as C_RoadController
	road_ctl.bus.tripped = true
	_panel._power.update_tab()
	check("шина отключена защитой: «Сбросить защиту шины» в подвале «Сети»", _panel._power._reset_btn.visible and _panel._power._reset_btn.text == "Сбросить защиту шины")
	_panel._power._on_reset_pressed()
	check("после сброса защита снята, кнопка скрыта", not road_ctl.bus.tripped and not _panel._power._reset_btn.visible)
	await _hide(ctl)
	var digital := await _show("dc_controller.3d.digital_controller_01")
	check("цифровой контроллер: свой блок, «Коммутатора» и «Прибора» нет", _blocks() == ["InfoDigitalControllerTab"] and not _blocks(InfoPowerTab).has("InfoDeviceNetTab"), "%s %s" % [_blocks(), _blocks(InfoPowerTab)])
	await _hide(digital)

	print("== W10p. Пульты, приборы, провода, стол, лист, аттракцион")
	var pult := await _show("dc_controller.3d.dc_3d_2")
	check("пульт: «Сеть» есть, «Настройки» нет", _tabs().has("Сеть") and not _tabs().has("Настройки"), str(_tabs()))
	check("пульт: блок «Пульт» в «Сети»", _blocks(InfoPowerTab) == ["InfoSourceNetTab"], str(_blocks(InfoPowerTab)))
	check("сброс защиты источника скрыт, пока защита не сработала", not _panel._power._reset_btn.visible)
	var src := (pult.get_comp(C_PowerSource) as C_PowerSource).source
	src.outputs[0].tripped = true
	_panel._power.update_tab()
	check("защита сработала: «Сбросить защиту источника» в подвале «Сети»", _panel._power._reset_btn.visible and _panel._power._reset_btn.text == "Сбросить защиту источника")
	_panel._power._on_reset_pressed()
	check("после сброса защита снята, кнопка скрыта", not src.outputs[0].tripped and not _panel._power._reset_btn.visible)
	await _hide(pult)
	var wire := await _show("dc_controller.wire.wire_01")
	check("провод: «Сеть» и «Настройки»", _tabs().has("Сеть") and _tabs().has("Настройки"), str(_tabs()))
	check("провод: блок «Провод» в обеих", _blocks(InfoPowerTab) == ["InfoWireNetTab"] and _blocks() == ["InfoDevicesTab"] and _heading(InfoDevicesTab) == "Провод")
	await _hide(wire)
	var fuse := await _show("dc_controller.switch.fuse_01")
	check("предохранитель: «Прибор» в «Сети», «Коммутатор» в «Настройках»", _blocks(InfoPowerTab) == ["InfoDeviceNetTab"] and _blocks() == ["InfoSwitchboxTab"], str(_blocks()))
	await _hide(fuse)
	var section := await _show("table.section.sec_50x50")
	check("секция стола: «Проводка секции» в «Сети», «Стол» в «Настройках»", _blocks(InfoPowerTab) == ["InfoTableNetTab"] and _blocks() == ["InfoTableTab"], str(_blocks(InfoPowerTab)))
	await _hide(section)
	var foam := await _show("terrain.foam.foam_20x20")
	check("лист: толщина в «Настройках», стадия в «Виде»", _blocks() == ["InfoFoamSettingsTab"] and _blocks(InfoVisualTab) == ["InfoTerrainTab"] and _tabs().has("Вид"), "%s %s" % [_blocks(), _blocks(InfoVisualTab)])
	await _hide(foam)
	for key in ["coaster_track.drive.ride_chain_15", "coaster_track.gate.ride_finish_10"]:
		var ride := await _show(key)
		var titles: Array = []
		for sec in InfoVisualTab._collect(ride):
			titles.append(sec.title)
		check("%s: параметры в «Настройках»" % key, _blocks() == ["InfoSectionsTab"], str(_blocks()))
		check("%s: на «Виде» только ложе" % key, titles == ["Ложе трака"], str(titles))
		await _hide(ride)

	_panel.queue_free()
	_factory.free()
	PGM.reset_state()
	print("ИТОГ: ", "OK" if _bad == 0 else "ОШИБОК %d" % _bad)


## Создаёт объект каталога и показывает его панели
func _show(key: String) -> Entity:
	var setting: EntitySetting = null
	for s in EntityCatalogProvider.load_all():
		if String(s.get_key()) == key:
			setting = s
	check("в каталоге есть %s" % key, setting != null)
	var entity := _factory.create_from_setting(setting)
	add_child(entity)
	await get_tree().process_frame
	await get_tree().physics_frame
	_panel.set_target(entity)
	for tab in _panel._tabs:
		if tab.can_show(entity):
			tab.refresh()
	return entity


func _hide(entity: Entity) -> void:
	_panel.set_target(null)
	entity.queue_free()
	await get_tree().process_frame


## Названия видимых вкладок
func _tabs() -> PackedStringArray:
	var res: PackedStringArray = []
	for tab in _panel._tabs:
		if tab.can_show(_panel.current_target):
			res.append(_panel.tab_container.get_tab_title(_panel.tab_container.get_tab_idx_from_control(tab.control)))
	return res


## Классы видимых блоков вкладки-хозяина: «Настройки» (по умолчанию), «Сеть» или «Вид»
func _blocks(host: Script = InfoSettingsTab) -> Array:
	var res: Array = []
	for tab in _panel._tabs:
		if is_instance_of(tab, host):
			for block in tab._blocks:
				if block.can_show(_panel.current_target):
					res.append(String((block.get_script() as Script).get_global_name()))
	return res


## Подпись блока (первая надпись в его контейнере)
func _heading(cls: Script) -> String:
	var block := _block(cls)
	if block == null or block.control.get_child_count() == 0:
		return ""
	return (block.control.get_child(0) as Label).text


func _block(cls: Script) -> InfoTab:
	for tab in _panel._tabs:
		for block in tab._blocks:
			if is_instance_of(block, cls):
				return block
	return null


## Видимые переключатели, списки и поля вкладки «Сеть» (кнопка сброса защиты в подвале не в счёт)
func _power_editable() -> Array:
	var res: Array = []
	var page := _panel._power.control.find_child("TabBody", true, false) as Node
	for c in page.find_children("*", "BaseButton", true, false):
		if (c as Control).is_visible_in_tree() or (c as Control).visible:
			res.append(c.name)
	return res
