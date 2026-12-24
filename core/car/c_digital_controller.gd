class_name C_DigitalController extends C_PowerDevice

# XX claude-car B1 (новый файл)
#####################
## Цифровой контроллер (ATTN_28 §28.7, CS6, шаг B1)
#####################
## Прибор на столе или полке (как контроллер сети дорог, `C_RoadController`) со своей шиной аксессуаров 12 В, питается от сети макета. Цифровая система: контроллер знает положение
## каждой машины на дороге (индекс движения `CSM.traffic`), держит зоны конфликта (`ConflictZone`) и включает цифровую «голову» машин: контроль дистанции и очередь на слиянии
## работают на всех машинах, как при помощи `distance_assist` и `merge_assist`, пока контроллер запитан. Нет питания (выключен, защита, нет сети): машины едут слепыми.
## В «Простом» цифровой контроллер виртуальный (опция `virtual_controller`), объект не нужен. Покрытие: весь стол, число контроллеров не ограничено (до шага D2, где тип системы машины
## задаёт навес «декодер», цифровой считается каждая машина на дороге).
## Таймаут `emergency_timeout`: машины, стоящие без движения дольше него без устройства, держащего их, считаются застрявшими (список в инфопанели, сообщение в журнал один раз),
## а тайм-аут ожидания в зонах конфликта становится равным ему (сброс тупика, `CSM.zone_timeout`). Машину цифровая система с дороги не снимает.

## Потребляемая мощность контроллера, Вт
const WATTS := 3.0
const STEP := 0.1
const REFRESH_PERIOD := 0.5

var dig_id := 0
var bus := AccessoryBus.new()

var _acc := 0.0
var _label_t := 0.0


func title() -> String:
	return "Цифровой контроллер %d" % dig_id


func positions() -> int:
	return 0


## Шина контроллера запитана: включена, защита не сработала, есть сеть макета
func powered() -> bool:
	return bus.powered(PGM.mains, PGM.rules.supply_required)


## Потребитель собственной шины: сам контроллер, Вт
func bus_watts() -> float:
	return WATTS


func state_text() -> String:
	var head := "работает"
	if bus.tripped:
		head = "отключён защитой"
	elif not bus.enabled:
		head = "выключен"
	elif not powered():
		head = "нет сети"
	return "%s\n%d маш., %.2f / %.1f А" % [head, known_vehicles().size(), bus.load_a, bus.i_max]


## Машины, которые контроллер знает: все на дороге (не снятые с неё). Пусто, если он не запитан
func known_vehicles() -> Array[C_RoadVehicle]:
	var res: Array[C_RoadVehicle] = []
	if not powered():
		return res
	for v in CSM.get_vehicles():
		if v.mode != C_RoadVehicle.Mode.OFF_ROAD and v.mode != C_RoadVehicle.Mode.FREE:
			res.append(v)
	return res


## Сводка по знаемым машинам: едут, стоят (едут режимом, но скорость нуль), остановлены устройством, в аварии, застряли
func counts() -> Dictionary:
	var c := {"driving": 0, "standing": 0, "halted": 0, "crashed": 0, "stuck": 0}
	for v in known_vehicles():
		match v.mode:
			C_RoadVehicle.Mode.DRIVING:
				if v.speed < 0.05:
					c.standing += 1
				else:
					c.driving += 1
			C_RoadVehicle.Mode.HALTED:
				c.halted += 1
			C_RoadVehicle.Mode.CRASHED:
				c.crashed += 1
		if v.stuck:
			c.stuck += 1
	return c


## Застрявшие машины со временем простоя, по убыванию
func stuck_vehicles() -> Array[C_RoadVehicle]:
	var res: Array[C_RoadVehicle] = []
	for v in known_vehicles():
		if v.stuck:
			res.append(v)
	res.sort_custom(func(a: C_RoadVehicle, b: C_RoadVehicle) -> bool: return a.idle_t > b.idle_t)
	return res


## Ручка прибора: защита сработала, нажатие сбрасывает её; иначе включает и выключает шину контроллера
func activate() -> void:
	if bus.tripped:
		bus.reset()
	else:
		bus.enabled = not bus.enabled
	_refresh()


func _knob_color() -> Color:
	if bus.tripped:
		return Color(0.95, 0.15, 0.1)
	if powered():
		return Color(0.2, 0.55, 0.95)
	return Color(0.55, 0.55, 0.6)


func on_entity_ready() -> void:
	bus.add_consumer(self)
	if not entity.has_comp(C_Ghost):
		CSM.register_digital(self)
	_refresh()


func on_component_added(type: Script) -> void:
	super(type)
	if type == C_Ghost:
		CSM.unregister_digital(self)


func on_component_removed(type: Script) -> void:
	super(type)
	if type == C_Ghost and entity != null and not entity.has_comp(C_Ghost):
		CSM.register_digital(self)
		_refresh()


func _exit_tree() -> void:
	if is_instance_valid(CSM):
		CSM.unregister_digital(self)
	super()


## Шаг шины контроллера, 10 Гц. Призрак стройки ничего не считает
func _physics_process(delta: float) -> void:
	if entity == null or entity.has_comp(C_Ghost):
		return
	_acc += delta
	_label_t += delta
	if _acc >= STEP:
		var dt := _acc
		_acc = 0.0
		if bus.step(dt, PGM.mains, PGM.rules.supply_required, PGM.load_for_lights, PGM.short_protection_on()) == "trip":
			print("⚡ Шина цифрового контроллера %d отключена защитой (нагрузка выше %.1f А)" % [dig_id, bus.i_max])
	if _label_t >= REFRESH_PERIOD:
		_label_t = 0.0
		_refresh()


# ------ СЕЙВ ------

func save_data() -> Dictionary:
	var d := bus.save_data()
	d["id"] = dig_id
	return d


func load_data(d: Dictionary) -> void:
	bus.load_data(d)
	var saved := int(d.get("id", 0))
	if saved > 0 and saved != dig_id:
		CSM.unregister_digital(self)
		dig_id = saved
		if entity != null and not entity.has_comp(C_Ghost):
			CSM.register_digital(self)
	_refresh()
