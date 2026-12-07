class_name C_RoadLink extends C_PowerInput

# XX claude-car CS4f (новый файл)
## Клемма связи навесов сегмента дороги с контроллером (ATTN_28 §28.5, CS4f). Вход вида ROAD (фиолетовый провод): к ней ведут провод от клеммы контроллера дорог.
## Есть у сегмента, пока на нём есть навесы (C_RoadDevices создаёт и убирает её сам). Питания по ней нет: питание навесам даёт шина контроллера,
## клемма лишь говорит, к какому контроллеру подключён сегмент (C_RoadDevices.wired_controller_id). Провод от клеммы к контроллеру важнее выбора в инфопанели.


func _init() -> void:
	kind = PowerTerminal.Kind.ROAD
	key = &"road"
	demand = Demand.LOGIC


func _comp_name() -> String:
	return "C_RoadLink"


## Номер контроллера, до клеммы которого дошёл провод, 0: провода нет или он никуда не ведёт
func controller_id() -> int:
	if not is_fed():
		return 0
	var src := trace.get("source") as PowerTerminal
	if src == null or not is_instance_valid(src) or src.host == null:
		return 0
	var c := src.host.get_comp(C_RoadController) as C_RoadController
	return c.ctrl_id if c != null else 0


## Навесов на сегменте больше нет: клемма уходит вместе с компонентом (провод с неё удалится сам)
func on_removed() -> void:
	_leave()
	if is_instance_valid(terminal):
		terminal.remove_from_group(&"power_terminal")
		terminal.collision_layer = 0
		terminal.queue_free()
	terminal = null
