extends Node

## Блоки «Настроек» и «Сети» из сцен и общие строки карточек (ATTN_17 §17.10, IP5).
## Запуск: открыть tests/info_blocks_test.tscn и нажать F6. Результат в Output: во всех строках OK, в конце ИТОГ: OK.

var _bad := 0
var _got: Variant


func check(label: String, cond: bool, detail: String = "") -> void:
	if not cond:
		_bad += 1
	print("  %s %s %s" % ["OK " if cond else "ОШИБКА", label, detail])


func _take(value: Variant) -> void:
	_got = value


func _nodes(path: String, names: Array) -> void:
	var node := (load(path) as PackedScene).instantiate()
	for unique: String in names:
		check("%s: %%%s" % [path.get_file(), unique], node.get_node_or_null("%" + unique) != null)
	node.free()


func _ready() -> void:
	print("### info_blocks_test")
	var dir := "res://ui/panels/info/layouts/blocks/"
	_nodes(dir + "road_vehicle.tscn", ["Info", "Flags", "FlagsReset", "Charge", "Motor", "Power", "Reverse", "LightBox",
			"DevHint", "DevEmpty", "DevList", "DevAdd", "DevInstall", "DevReset"])
	_nodes(dir + "car_device_card.tscn", ["Title", "Remove", "Hint", "Params"])
	_nodes(dir + "road_devices.tscn", ["Ctrl", "CtrlState", "Empty", "List", "AddKind", "AddButton"])
	_nodes(dir + "road_device_card.tscn", ["Title", "Remove", "Pos", "PosStart", "PosMid", "PosEnd", "RouteRow", "Route",
			"Group", "Params", "Status"])

	_nodes(dir + "foam_settings.tscn", ["Levels", "WallRow", "Wall", "BatterRow", "Side", "Batter"])
	_nodes(dir + "table.tscn", ["Info", "Support", "Apron", "Height", "Aisle"])
	_nodes(dir + "wire_settings.tscn", ["Twist", "Color"])
	_nodes(dir + "switchbox.tscn", ["PosBox", "PosSample", "FuseBox", "Limit", "Replace", "CountRow", "CountLabel", "Count", "Latching", "Accessory", "OutRow", "OutLimit"])
	_nodes(dir + "road_controller.tscn", ["Info", "Limit", "Power", "Program", "TimeARow", "TimeALabel", "TimeA", "TimeBRow", "TimeBLabel", "TimeB", "ProgState", "List"])
	_nodes(dir + "digital_controller.tscn", ["Info", "Limit", "Power", "Reset", "List"])
	_nodes(dir + "source_net.tscn", ["Info"])
	_nodes(dir + "wire_net.tscn", ["Info"])
	_nodes(dir + "device_net.tscn", ["State"])
	_nodes(dir + "table_net.tscn", ["Info", "Problems"])

	_nodes(dir + "mechanisms.tscn", ["MechGroup", "MechList", "OpenAll", "CloseAll", "LightGroup", "LightSep", "LightList", "LightsOn", "LightsOff", "EmitGroup", "EmitSep", "EmitList", "EmitsOn", "EmitsOff"])
	_nodes(dir + "mech_row.tscn", ["Title", "Status", "Slider", "Check", "Enabled"])
	_nodes(dir + "light_row.tscn", ["Title", "Status", "Slider", "Gain", "Check", "Auto", "Enabled"])
	_nodes(dir + "emit_row.tscn", ["Title", "Status", "Slider", "Level", "Check"])
	_nodes(dir + "terrain_stage.tscn", ["Stage"])
	_nodes("res://ui/panels/info/layouts/hints_tab.tscn", ["DescGroup", "Description", "LinesGroup", "Lines", "KeysGroup", "Keys", "Empty"])

	var box := VBoxContainer.new()
	add_child(box)
	var spin := InfoSectionView.spin_row(box, "Число", 5.0, 0.0, 10.0, 0.5, _take)
	check("число: значение без вызова setter", is_equal_approx(spin.value, 5.0) and _got == null)
	spin.value = 7.0
	check("число: правка зовёт setter", _got != null and is_equal_approx(float(_got), 7.0))
	var list := InfoSectionView.list_row(box, "Список", ["а", "б"], 1, _take)
	check("список: пункты и выбор", list.item_count == 2 and list.selected == 1)
	InfoSectionView.check_row(box, "Флажок", true, _take)
	var edit := InfoSectionView.text_row(box, "Текст", "abc", "пусто")
	check("текст", edit.text == "abc" and edit.placeholder_text == "пусто")
	box.queue_free()
	print("ИТОГ: ", "OK" if _bad == 0 else "ОШИБОК %d" % _bad)
