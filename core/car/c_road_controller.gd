class_name C_RoadController extends C_PowerDevice

# XX claude-car CS4f (новый файл)
#####################
## Контроллер сети дорог (ATTN_28 §28.5, CS4f), по образцу блока Traffic-Control Faller 161651
#####################
## Отдельный прибор на столе или полке (как пульт шины C_BusSource). У него своя шина аксессуаров 12 В (`bus`), отделённая от общей `PGM.bus`
## и от шин других контроллеров. Навесы дороги (RoadDevice) подключаются к контроллеру в инфопанели: блок «Навесы», строка «Питание от».
## Подключённые навесы питаются от шины контроллера и грузят её, а не общую. Нагрузка считается по правилу load_for_lights (D7) и защите
## по пределу тока i_max, как у общей шины. Сеть макета (`PGM.mains`) питает шину контроллера так же, как общую.
## Ручка прибора: включить и выключить шину контроллера, при сработавшей защите сбросить её. Цвет ручки: зелёная запитана, красная защита,
## серая выключена или нет сети. Контроллер выключен или без сети: подключённые навесы без питания (стоп не держит, перевод и парковка не работают).
## Номер контроллера (`ctrl_id`) выдаёт CSM, хранится в сейве, по нему навесы находят свой контроллер.
## Провод: у контроллера фиолетовая клемма связи (вид ROAD), у сегмента с навесами такая же (C_RoadLink). Провод, проложенный инструментом «Провод»,
## подключает сегмент к контроллеру и важнее выбора в инфопанели. Программы (времена остановок, последовательности перевода, запуск парковки) в следующем этапе.

const STEP := 0.1
const REFRESH_PERIOD := 0.5

var ctrl_id := 0
var bus := AccessoryBus.new()

var _acc := 0.0
var _label_t := 0.0


func title() -> String:
	return "Контроллер дорог %d" % ctrl_id


## Выход связи: фиолетовая клемма на лицевой грани, к ней идут провода от клемм сегментов с навесами (клемма выше по току принимает несколько проводов)
func _build_terminals() -> void:
	term_kind = PowerTerminal.Kind.ROAD
	_add_term(&"road", PowerTerminal.Role.SRC, 0.0)


func positions() -> int:
	return 0


func state_text() -> String:
	var head := "запитан"
	if bus.tripped:
		head = "отключён защитой"
	elif not bus.enabled:
		head = "выключен"
	elif not powered():
		head = "нет сети"
	return "%s\n%d устр., %.2f / %.1f А" % [head, connected_count(), bus.load_a, bus.i_max]


## Шина контроллера запитана: включена, защита не сработала, есть сеть макета
func powered() -> bool:
	return bus.powered(PGM.mains, PGM.rules.supply_required)


## Хозяева навесов, подключённые к этому контроллеру
func connected_hosts() -> Array[C_RoadDevices]:
	return CSM.hosts_of_controller(ctrl_id)


func connected_count() -> int:
	return connected_hosts().size()


## Потребитель собственной шины: мощность всех подключённых навесов, Вт
func bus_watts() -> float:
	var w := 0.0
	for h in connected_hosts():
		if not h.is_inactive():
			w += h.device_watts()
	return w


## Ручка: защита сработала, нажатие сбрасывает её; иначе включает и выключает шину контроллера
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
		return Color(0.2, 0.85, 0.25)
	return Color(0.55, 0.55, 0.6)


func on_entity_ready() -> void:
	bus.add_consumer(self)
	if not entity.has_comp(C_Ghost):
		CSM.register_controller(self)
	_refresh()


func on_component_added(type: Script) -> void:
	super(type)
	if type == C_Ghost:
		CSM.unregister_controller(self)


func on_component_removed(type: Script) -> void:
	super(type)
	if type == C_Ghost and entity != null and not entity.has_comp(C_Ghost):
		CSM.register_controller(self)
		_refresh()


func _exit_tree() -> void:
	if is_instance_valid(CSM):
		CSM.unregister_controller(self)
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
			print("⚡ Шина контроллера дорог %d отключена защитой (нагрузка выше %.1f А)" % [ctrl_id, bus.i_max])
	if _label_t >= REFRESH_PERIOD:
		_label_t = 0.0
		_refresh()


# ------ СЕЙВ ------

func save_data() -> Dictionary:
	var d := bus.save_data()
	d["id"] = ctrl_id
	return d


func load_data(d: Dictionary) -> void:
	bus.load_data(d)
	var saved := int(d.get("id", 0))
	if saved > 0 and saved != ctrl_id:
		CSM.unregister_controller(self)
		ctrl_id = saved
		if entity != null and not entity.has_comp(C_Ghost):
			CSM.register_controller(self)
	_refresh()
