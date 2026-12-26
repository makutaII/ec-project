extends Node

## Тест света машины (ATTN_28 §28.4). Запуск: tests/car_lights_test.tscn, F6, смотреть Output. FAIL быть не должно.
## Сценарии: 1) правила яркости без нод; 2) красная машина из каталога: лампы по габаритам, режимы, сейв.

const CAR_PATH := "res://data/cars/objects/car_red.tres"

var _fails := 0


func check(title: String, ok: bool) -> void:
	if not ok:
		_fails += 1
	print(("  OK    " if ok else "  FAIL  "), title)


func _ready() -> void:
	print("== 1. Правила")
	var roles := ["headlight_l", "taillight_l", "turn_fl", "turn_fr", "beacon_1", "beacon_2", "marker_s_1"]
	var day := CarLights.levels(roles, {"on_road": true}, 0.0)
	check("днём на ходу всё выключено", day.values().all(func(v: float) -> bool: return v == 0.0))
	var night := CarLights.levels(roles, {"on_road": true, "night": true}, 0.0)
	check("ночью ближний, габариты и задний фонарь", is_equal_approx(night[&"headlight_l"], CarLights.LOW)
			and is_equal_approx(night[&"taillight_l"], CarLights.TAIL) and night[&"marker_s_1"] > 0.0)
	check("торможение: фонарь на полную", CarLights.levels(roles, {"braking": true}, 0.0)[&"taillight_l"] == 1.0)
	var left := CarLights.levels(roles, {"turn": -1}, 0.0)
	check("поворот влево мигает только левый", left[&"turn_fl"] == 1.0 and left[&"turn_fr"] == 0.0)
	check("вторая половина периода: погас", CarLights.levels(roles, {"turn": -1}, 0.5)[&"turn_fl"] == 0.0)
	var crash := CarLights.levels(roles, {"crashed": true}, 0.0)
	check("авария: аварийка", crash[&"turn_fl"] == 1.0 and crash[&"turn_fr"] == 1.0)
	var em := CarLights.levels(roles, {"on_road": true, "emergency": true}, 0.0)
	check("маяки спецмашины мигают по очереди", em[&"beacon_1"] != em[&"beacon_2"])
	check("нет питания: темно", CarLights.levels(roles, {"power": false, "braking": true}, 0.0)[&"taillight_l"] == 0.0)
	check("группы переключателей", CarLights.groups_of(roles) == [&"head", &"high", &"beacon", &"hazard"])
	check("задний ход: белый фонарь", CarLights.levels(["reverse_1"], {"reversing": true}, 0.0)[&"reverse_1"] == 1.0
			and CarLights.levels(["reverse_1"], {}, 0.0)[&"reverse_1"] == 0.0)
	check("роль не света не семейство", CarLights.family("wheel_1") == "" and CarLights.family("marker_f_12") == "marker_f")

	print("== 2. Машина из каталога")
	var e: Entity = EntityFactory.new().create_from_setting(load(CAR_PATH))
	add_child(e)
	await get_tree().physics_frame
	var mech := e.get_comp(C_Mechanisms) as C_Mechanisms
	var sig := e.get_comp(C_CarSignals) as C_CarSignals
	check("есть механизмы и автоматика света", mech != null and sig != null)
	check("девять ламп по габаритам", mech.get_light_list().size() == 9 and mech.get_light_list().all(func(i: Dictionary) -> bool: return i.found))
	sig.set_mode(&"head", CarLights.Mode.ON)
	check("режим «Вкл»: ближний горит", _target(mech, &"headlight_l") > 0.5)
	sig.set_mode(&"head", CarLights.Mode.OFF)
	check("режим «Выкл»: ближний погас", _target(mech, &"headlight_l") < 0.01)
	var data := sig.save_data()
	sig.modes = {}
	sig.load_data(data)
	check("режимы сохраняются", sig.mode_of(&"head") == CarLights.Mode.OFF)

	print("== 3. Плафоны модели")
	var model := Node3D.new()
	add_child(model)
	_plafon(model, "beacon_1", Color(0.9, 0.05, 0.05))
	_plafon(model, "turn_fl", Color(0.9, 0.9, 0.9))
	var by_id := {}
	for c in CarLights.build(CarConfig.new(), PartRegistry.build(model), model):
		by_id[c.id] = c
	var red: LightConfig = by_id[&"beacon_1"]
	check("светится сам плафон", red.glow_shape == LightConfig.GlowShape.MESH)
	check("красное стекло даёт красный свет", red.glow_from_model and red.color.r > 0.8 and red.color.g < 0.2)
	var clear: LightConfig = by_id[&"turn_fl"]
	check("прозрачный поворотник остаётся оранжевым", not clear.glow_from_model and clear.color.is_equal_approx(CarLights.ORANGE))
	check("цвет из Blender списком и строкой", CarLights.parse_color([0.0, 1.0, 0.0], Color.RED) == Color.GREEN
			and CarLights.parse_color("#0000ff", Color.RED) == Color.BLUE)

	print("== 4. Выключатель, яркость, модель без паспорта")
	sig.set_mode(&"head", CarLights.Mode.ON)
	var veh := e.get_comp(C_RoadVehicle) as C_RoadVehicle
	veh.power_on = false
	sig.apply_now()
	check("выключенная машина темна и без мотора", _target(mech, &"headlight_l") < 0.01 and not veh.motor_on())
	veh.power_on = true
	sig.apply_now()
	check("включили: снова светит", _target(mech, &"headlight_l") > 0.5)
	sig.set_gain(&"head", 1.5)
	check("яркость группы", is_equal_approx(sig.gain_of(&"head"), 1.5))
	var root := Node3D.new()
	add_child(root)
	var player := AnimationPlayer.new()
	var lib := AnimationLibrary.new()
	var anim := Animation.new()
	anim.length = 2.0
	lib.add_animation(&"mech_door", anim)
	player.add_animation_library(&"", lib)
	root.add_child(player)
	var none: Array[MechanismConfig] = []
	var found := C_Mechanisms.with_model_mechanisms(root, none)
	check("действие mech_door стало механизмом", found.size() == 1 and found[0].id == &"door" and is_equal_approx(found[0].duration, 2.0))
	check("запись паспорта главнее", C_Mechanisms.with_model_mechanisms(root, found).size() == 1)
	var wagon := Node3D.new()
	add_child(wagon)
	_plafon(wagon, "headlight_f", Color(0.9, 0.9, 0.9))
	var none_l: Array[LightConfig] = []
	var lamps := CarLights.build_rolling_stock(PartRegistry.build(wagon), wagon, none_l)
	check("плафон вагона без паспорта: по направлению", lamps.size() == 1 and lamps[0].rule == LightConfig.Rule.DIRECTION
			and lamps[0].glow_shape == LightConfig.GlowShape.MESH)

	print("== Итого: %s" % ("всё прошло" if _fails == 0 else "провалено проверок: %d" % _fails))


func _plafon(model: Node3D, role: String, color: Color) -> void:
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	box.material = mat
	mi.mesh = box
	mi.set_meta(&"extras", {"role": role})
	model.add_child(mi)


func _target(mech: C_Mechanisms, id: StringName) -> float:
	for i in mech.get_light_list():
		if i.id == id:
			return i.target
	return -1.0
