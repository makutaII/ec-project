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
	check("роль не света не семейство", CarLights.family("wheel_1") == "" and CarLights.family("marker_f_12") == "marker_f")

	print("== 2. Машина из каталога")
	var e: Entity = EntityFactory.new().create_from_setting(load(CAR_PATH))
	add_child(e)
	await get_tree().physics_frame
	var mech := e.get_comp(C_Mechanisms) as C_Mechanisms
	var sig := e.get_comp(C_CarSignals) as C_CarSignals
	check("есть механизмы и автоматика света", mech != null and sig != null)
	check("восемь ламп по габаритам", mech.get_light_list().size() == 8 and mech.get_light_list().all(func(i: Dictionary) -> bool: return i.found))
	sig.set_mode(&"head", CarLights.Mode.ON)
	check("режим «Вкл»: ближний горит", _target(mech, &"headlight_l") > 0.5)
	sig.set_mode(&"head", CarLights.Mode.OFF)
	check("режим «Выкл»: ближний погас", _target(mech, &"headlight_l") < 0.01)
	var data := sig.save_data()
	sig.modes = {}
	sig.load_data(data)
	check("режимы сохраняются", sig.mode_of(&"head") == CarLights.Mode.OFF)

	print("== Итого: %s" % ("всё прошло" if _fails == 0 else "провалено проверок: %d" % _fails))


func _target(mech: C_Mechanisms, id: StringName) -> float:
	for i in mech.get_light_list():
		if i.id == id:
			return i.target
	return -1.0
