class_name C_RoadDevices extends ICapability

###########################
## Навесы сегмента дороги: список электроустройств Car System (ATTN_28 §28.5, CS4c)
###########################
## Хозяин навесов (RoadDevice): есть у каждого сегмента дороги. Игрок вешает навесы в инфопанели (блок «Навесы» во вкладке «Настройки»):
## тип и положение на сегменте. Хозяин строит лампы и области кликов, считает мощность на шине аксессуаров, сохраняет список,
## регистрируется в CSM (машины ищут точки остановки, CSM гоняет тик датчиков). Готовые сборки (например, остановка 161930:
## сенсор, перевод и стоп) задаёт RoadDevicesSettings в .tres сегмента.
## Призрак и сегмент в драге навесами не работают.

const LAMP_SIZE := 0.8
const LAMP_OUT := 0.9        # ю от края полотна
const LEVER_SIZE := 1.4

var devices: Array[RoadDevice] = []
## Навесы самого куска (стопы переезда): не сохраняются, в инфопанели и на столе их нет
var builtin: Array[RoadDevice] = []
## Растёт при любом изменении списка и состояния, по нему инфопанель перестраивает свои виджеты
var version := 0
## Навесы из паспорта (RoadDevicesSettings), создаются при готовности сущности, если сейв их не задал
var defaults: Array[RoadDeviceConfig] = []

## XX claude-car CS4f. Подключение к контроллеру сети: 0 общая шина PGM.bus (виртуальная, как раньше), больше 0 шина контроллера с этим номером.
## Контроллер удалён или без питания: навесы без питания
var controller_id := 0

## Клемма связи с контроллером (C_RoadLink): есть, пока у сегмента есть навесы
var link: C_RoadLink

var _inactive := false
var _loaded := false


func on_entity_ready() -> void:
	_inactive = entity.has_comp(C_Ghost) or entity.has_comp(C_Drag)
	if not _loaded:
		for cfg in defaults:
			if cfg == null or cfg.kind() == &"":
				continue
			var dev := RoadDevice.make_from_config(cfg)
			dev.host = self
			devices.append(dev)
	CSM.register_devices(self)
	if not _inactive:
		PGM.bus.add_consumer(self)
	_rebuild_indicators()
	_sync_link()


func _exit_tree() -> void:
	if is_instance_valid(CSM):
		CSM.unregister_devices(self)
	if is_instance_valid(PGM):
		PGM.bus.remove_consumer(self)


func on_component_added(t: Script) -> void:
	if t == C_Ghost or t == C_Drag:
		_set_inactive(true)
	if t == C_Ghost:
		_sync_link()


func on_component_removed(t: Script) -> void:
	_set_inactive((t != C_Drag and entity.has_comp(C_Drag)) or (t != C_Ghost and entity.has_comp(C_Ghost)))
	if t == C_Ghost:
		_sync_link()


func _set_inactive(v: bool) -> void:
	if v == _inactive:
		return
	_inactive = v
	if _inactive:
		PGM.bus.remove_consumer(self)
	else:
		PGM.bus.add_consumer(self)
	for d in devices:
		d.set_lever_active(not _inactive)
	touch()


func is_inactive() -> bool:
	return _inactive


func touch() -> void:
	version += 1


# ==========================================
# Маршруты сегмента
# ==========================================

## Кривая маршрута r сегмента (-1 или нет такого: первый маршрут)
func route_curve(r: int) -> Curve3D:
	var pc := entity.get_comp(C_Path) as C_Path
	if pc == null:
		return null
	if r >= 0 and r < pc.routes.size():
		return pc.routes[r]
	return pc.routes[0] if not pc.routes.is_empty() else pc.curve


func route_length(r: int) -> float:
	var c := route_curve(r)
	return c.get_baked_length() if c != null else 0.0


func route_count() -> int:
	var pc := entity.get_comp(C_Path) as C_Path
	return maxi(1, pc.routes.size()) if pc != null else 1


# ==========================================
# Список навесов
# ==========================================

## Новый навес по умолчанию: положение по виду (сенсор у входа, перевод в начале, стоп и парковка посередине)
func add_device(kind: StringName) -> RoadDevice:
	var dev := RoadDevice.make(kind)
	dev.host = self
	var length := route_length(0)
	match kind:
		RoadDevice.KIND_SENSOR:
			dev.s = minf(1.0, length)
		RoadDevice.KIND_DRIVE:
			dev.s = minf(0.5, length)
		_:
			dev.s = length * 0.5
	devices.append(dev)
	_rebuild_indicators()
	_sync_link()
	touch()
	return dev


func remove_device(dev: RoadDevice) -> void:
	devices.erase(dev)
	dev.free_indicator()
	_rebuild_indicators()
	_sync_link()
	touch()


## Положение или маршрут навеса изменили: лампы переставляем, список и версия те же (инфопанель не перестраивается)
func reposition() -> void:
	_rebuild_indicators()


func _rebuild_indicators() -> void:
	for d in devices:
		d.free_indicator()
	if entity == null or entity.has_comp(C_Ghost):
		return
	var i := 0
	for d in devices:
		d.build_indicator(i)
		i += 1


# ==========================================
# Выбор маршрута машиной (CS4g)
# ==========================================

## Развилка с приводом перевода: маршрут выбирает сама машина по флагам (C_Path.vehicle_routes), стрелка не решает за всех. Так машина без нужного
## флага едет мимо кармана, даже когда автобус стоит в нём, а следом за автобусом в карман не заезжают чужие
func _sync_routing() -> void:
	var path := entity.get_comp(C_Path) as C_Path if entity != null else null
	if path == null:
		return
	var want := path.routes.size() > 1 and not path.parallel_routes
	if want:
		want = false
		for d in devices:
			if d.kind == RoadDevice.KIND_DRIVE:
				want = true
	if path.vehicle_routes != want:
		path.vehicle_routes = want


## Маршрут для машины v, въезжающей на сегмент в точке probe (мир). Привод решает, только если въезд с общего начала маршрутов, иначе маршрут въезда
func route_for(v: C_RoadVehicle, entry: int, probe: Vector3) -> int:
	var path := entity.get_comp(C_Path) as C_Path
	if path == null:
		return entry
	var near := path.routes_near(probe)
	if near.size() < 2:
		return entry
	for d in devices:
		if d.kind == RoadDevice.KIND_DRIVE:
			var r := d.route_for_vehicle(v)
			if near.has(r):
				return r
	return entry


# ==========================================
# Клемма связи с контроллером (CS4f)
# ==========================================

## Клемма нужна, пока на сегменте есть навесы и он не призрак. Нет навесов: клемма и провод с неё убираются
func _sync_link() -> void:
	if entity == null or not is_inside_tree():
		return
	var want := not devices.is_empty() and not entity.has_comp(C_Ghost)
	var have := is_instance_valid(link)
	if want and not have:
		link = C_RoadLink.new()
		entity.add_component(link)
	elif not want and have:
		entity.remove_component(C_RoadLink)
		link = null
		PGM.request_recalculate()
		return
	if want:
		_place_link()


## Клемма у середины маршрута, с той стороны, где нет ламп (лампы справа, клемма слева)
func _place_link() -> void:
	if not is_instance_valid(link) or not is_instance_valid(link.terminal):
		return
	var path := entity.get_comp(C_Path) as C_Path
	var curve := route_curve(0)
	var at := Vector3.ZERO
	if curve != null and curve.get_baked_length() > 0.0 and path != null and path.path_node != null:
		at = _point_in_entity(path.path_node, curve.sample_baked(curve.get_baked_length() * 0.5))
	var side := (path.bed_half_width() if path != null else 2.5) + LAMP_OUT
	var y := (path.head_height() if path != null else 0.3) + LAMP_SIZE * 0.5
	link.terminal.position = Vector3(at.x - side, at.y + y, at.z)


## Точка в координатах узла node, пересчитанная в координаты сущности по цепочке родителей
func _point_in_entity(node: Node3D, p: Vector3) -> Vector3:
	var xf := Transform3D.IDENTITY
	var cur: Node = node
	while cur != null and cur != entity:
		if cur is Node3D:
			xf = (cur as Node3D).transform * xf
		cur = cur.get_parent()
	return xf * p


# ==========================================
# Тик CSM и шина
# ==========================================

## vehicles: машины, сейчас стоящие или едущие по этому куску
func tick(dt: float, vehicles: Array) -> void:
	_sync_routing()
	for d in holders():
		d.tick(dt, vehicles)


## Все действующие навесы: игрока и встроенные
func holders() -> Array:
	return devices if builtin.is_empty() else devices + builtin


## Мощность всех навесов, Вт (на какой бы шине они ни стояли)
func device_watts() -> float:
	var w := 0.0
	for d in holders():
		w += d.bus_watts()
	return w


## Потребитель общей шины PGM.bus: подключённые к контроллеру навесы грузят его шину, не общую (CS4f)
func bus_watts() -> float:
	return 0.0 if effective_controller_id() > 0 else device_watts()


## Контроллер, к которому подключён хозяин, или null
func controller() -> C_RoadController:
	var id := effective_controller_id()
	return CSM.controller_by_id(id) if id > 0 else null


## Номер контроллера, к которому ведёт провод с клеммы связи, 0: провода нет
func wired_controller_id() -> int:
	return link.controller_id() if is_instance_valid(link) else 0


## Действующий номер контроллера: провод важнее выбора в инфопанели, 0: общая шина
func effective_controller_id() -> int:
	var w := wired_controller_id()
	return w if w > 0 else controller_id


## Запитаны ли навесы: общая шина или шина контроллера (CS4f)
func bus_powered() -> bool:
	if CSM.rules.virtual_controller:   # CS6 A3, ворота G4: в «Простом» питание и подключение навесов делает игра сама, контроллер и провод не нужны
		return true
	if effective_controller_id() <= 0:
		return PGM.bus_powered_for(entity)   # у куска с клеммой шины (переезд) при обязательной проводке нужен провод
	var c := controller()
	return c != null and c.powered()


func set_controller(id: int) -> void:
	id = maxi(id, 0)
	if id == controller_id:
		return
	controller_id = id
	touch()


## Питание словами для инфопанели
func power_text() -> String:
	if CSM.rules.virtual_controller:
		return "питание виртуальное (контроллер и провод не нужны)"
	var id := effective_controller_id()
	if id <= 0:
		if not PGM.bus_powered():
			return "нет питания шины"
		return "питание есть" if PGM.bus_powered_for(entity) else "нет провода от шины"
	var c := controller()
	if c == null:
		return "контроллер %d не найден, нет питания" % id
	return "питание есть" if c.powered() else "нет питания контроллера %d" % id


## Клик по лампе (SelectTool шлёт, когда луч попал в слой handles и у сущности есть этот компонент)
func on_lever_pressed(data: Dictionary) -> void:
	var col := data.get("collider") as Node
	if col == null or not col.has_meta(&"road_device_index") or not entity.is_ancestor_of(col):
		return
	var idx := int(col.get_meta(&"road_device_index"))
	if idx < 0 or idx >= devices.size():
		return
	data["consumed"] = true
	var d := devices[idx]
	match d.kind:
		RoadDevice.KIND_STOP, RoadDevice.KIND_CHARGER:
			d.toggle()
		RoadDevice.KIND_PARKING:
			d.release()
		RoadDevice.KIND_DRIVE:
			d.throw()


# ==========================================
# Сейв
# ==========================================

func save_data() -> Dictionary:
	var list: Array = []
	for d in devices:
		list.append(d.to_dict())
	return {
		'comp_path': get_script().resource_path,
		'comp_name': get_script().resource_path.get_file().get_basename(),
		'devices': list,
		'controller': controller_id,
	}


func load_data(data: Dictionary) -> void:
	_loaded = true
	controller_id = maxi(int(data.get("controller", 0)), 0)
	for d in devices:
		d.free_indicator()
	devices.clear()
	for dict in data.get("devices", []):
		var dev := RoadDevice.make(StringName((dict as Dictionary).get("kind", "stop")), dict)
		dev.host = self
		devices.append(dev)
	_rebuild_indicators()
	_sync_link()
	touch()
