extends Node

# XX claude-car CS4f (новый файл)
## Тест паспортов навесов (ATTN_28, CS4f): список ресурсов RoadDeviceConfig в паспорте сегмента вместо массива словарей.
## Запуск: tests/road_device_config_test.tscn, F6, смотреть Output. Красных строк FAIL быть не должно.
## Сценарии: 1) классы паспортов и значения по умолчанию; 2) паспорта сегментов (стоп, парковка, сенсор, остановка 161930) дают те же навесы, что давали словари;
## 3) навес, который вешает игрок, берёт значения по умолчанию из паспорта вида; 4) значения из сейва поверх паспорта.

const ROAD_DIR := "res://data/roads/objects/"

var _fails := 0


func check(title: String, ok: bool) -> void:
	if not ok:
		_fails += 1
	print(("  OK    " if ok else "  FAIL  "), title)


func piece(s: EntitySetting) -> Entity:
	var f := EntityFactory.new()
	var e := f.create_from_setting(s)
	f.free()
	add_child(e)
	return e


func _devs(path: String) -> Array[RoadDevice]:
	var e := piece(load(ROAD_DIR + path) as EntitySetting)
	await get_tree().physics_frame
	var h := e.get_comp(C_RoadDevices) as C_RoadDevices
	return h.devices


func _ready() -> void:
	print("== 1. Паспорта по видам")
	for k in RoadDevice.KINDS:
		var c := RoadDeviceConfig.for_kind(k)
		check("для вида %s есть паспорт, вид совпадает" % k, c != null and c.kind() == k)
	check("общие поля по умолчанию", RoadStopConfig.new().route == -1 and RoadStopConfig.new().group == &"" and is_equal_approx(RoadStopConfig.new().s, 5.0))
	check("сенсор: зона 2, флага нет", is_equal_approx(RoadSensorConfig.new().zone, 2.0) and RoadSensorConfig.new().flag == &"")
	check("стоп: катушка включена, время 0", RoadStopConfig.new().enabled and RoadStopConfig.new().hold_time == 0.0)
	check("перевод: цель 1, по умолчанию 0", RoadSwitchDriveConfig.new().target_route == 1 and RoadSwitchDriveConfig.new().idle_route == 0)

	print("== 2. Паспорта сегментов")
	var stop := await _devs("road_stop_10.tres")
	check("стоп-секция: один стоп в 5 ю на любом маршруте, держит 1 с (паспорт сегмента)", stop.size() == 1 and stop[0].kind == RoadDevice.KIND_STOP \
			and is_equal_approx(stop[0].s, 5.0) and stop[0].route == -1 and stop[0].enabled and is_equal_approx(stop[0].hold_time, 1.0))
	var park := await _devs("road_parking_10.tres")
	check("парковка: одна, в 5 ю", park.size() == 1 and park[0].kind == RoadDevice.KIND_PARKING and is_equal_approx(park[0].s, 5.0))
	var sen := await _devs("road_sensor_10.tres")
	check("сенсор: один", sen.size() == 1 and sen[0].kind == RoadDevice.KIND_SENSOR)
	var bus := await _devs("road_busstop_l.tres")
	check("остановка 161930: сенсор, перевод, стоп", bus.size() == 3 and bus[0].kind == RoadDevice.KIND_SENSOR and bus[1].kind == RoadDevice.KIND_DRIVE and bus[2].kind == RoadDevice.KIND_STOP)
	check("сенсор остановки: s 1, флаг bus, группа bus, зона 2", is_equal_approx(bus[0].s, 1.0) and bus[0].flag == &"bus" and bus[0].group == &"bus" and is_equal_approx(bus[0].zone, 2.0))
	check("перевод: s 0.5, группа bus, цель 1, по умолчанию 0", is_equal_approx(bus[1].s, 0.5) and bus[1].group == &"bus" and bus[1].target_route == 1 and bus[1].idle_route == 0)
	check("стоп остановки: s 29.8 на маршруте 1, держит 1 с (паспорт сегмента)", is_equal_approx(bus[2].s, 29.8) and bus[2].route == 1 and is_equal_approx(bus[2].hold_time, 1.0) and bus[2].enabled)
	var busr := await _devs("road_busstop_r.tres")
	check("остановка 161930 вправо: сенсор, перевод, стоп; стоп на маршруте 1 держит 1 с", busr.size() == 3 and busr[2].kind == RoadDevice.KIND_STOP and busr[2].route == 1 \
			and is_equal_approx(busr[2].s, 29.8) and is_equal_approx(busr[2].hold_time, 1.0) and busr[0].flag == &"bus")
	var s10 := await _devs("road_s10.tres")
	check("голый сегмент без навесов", s10.is_empty())

	print("== 3. Навес игрока")
	var dev := RoadDevice.make(RoadDevice.KIND_SENSOR)
	check("значения по умолчанию из паспорта вида", dev.kind == RoadDevice.KIND_SENSOR and is_equal_approx(dev.zone, 2.0) and dev.flag == &"")
	var cfg := RoadStopConfig.new()
	cfg.hold_time = 7.5
	cfg.s = 12.0
	cfg.group = &"g1"
	var d2 := RoadDevice.make_from_config(cfg)
	check("из паспорта: вид, положение, группа, время", d2.kind == RoadDevice.KIND_STOP and is_equal_approx(d2.s, 12.0) and d2.group == &"g1" and is_equal_approx(d2.hold_time, 7.5))

	print("== 4. Сейв поверх паспорта")
	var d3 := RoadDevice.make(RoadDevice.KIND_STOP, {"s": 3.0, "hold_time": 2.0, "enabled": false})
	check("значения сейва заменяют паспорт, остальное из паспорта", is_equal_approx(d3.s, 3.0) and is_equal_approx(d3.hold_time, 2.0) and not d3.enabled and d3.route == -1)
	var back := RoadDevice.make(RoadDevice.KIND_STOP, d3.to_dict())
	check("сейв и загрузка дают то же", back.to_dict() == d3.to_dict())

	print("ИТОГ: ", "OK" if _fails == 0 else "ОШИБОК %d" % _fails)
