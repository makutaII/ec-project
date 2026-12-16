class_name PowerSource extends RefCounted

#####################
## Источник питания: пульт (ATTN_10 §10.5.5, D2)
#####################
## Состояние пульта живёт здесь, а не в панели и не в `power_pwm`. Панель (2D) или сущность (3D, D4) только
## передаёт команды через `PGM.set_command` и читает состояние. Выводы выдаёт PGM (`register_source`).

var id := 0
var model: StringName = PowerModels.MULTI
var outputs: Array[PowerOutput] = []
var enabled := true
## Аварийный стоп рукой: все выводы источника без напряжения, команды сохраняются (Q8)
var estop := false
## Вывод, выбранный на панели: -1 все, 0 никакой, иначе метка (ContourSlider)
var selected := -1
## XX claude-wire W10j: кто сейчас управляет источником: панели (2D) и сущности (3D-пульт). Первый в списке это хозяин: тот, кто источник
## занял или создал. Пуст: источник свободен (стол без панели, смена дизайна). Не пишется в сейв: привязка восстанавливается по `id`.
## Подключают через PGM.attach_controller и PGM.detach_controller. Без типа: в списке может остаться освобождённый объект
var controllers: Array = []


func data() -> Dictionary:
	return PowerModels.get_model(model)


func needs_supply() -> bool:
	return bool(data().get("needs_supply", true))


func has_protection() -> bool:
	return bool(data().get("protection", true))


func output_by_label(label: int) -> PowerOutput:
	for o in outputs:
		if o.label == label:
			return o
	return null


func labels() -> Array[int]:
	var res: Array[int] = []
	for o in outputs:
		res.append(o.label)
	return res


## Никто не управляет
func is_free() -> bool:
	return host() == null


## Хозяин: первый живой управляющий, null если источник свободен
func host() -> Object:
	for c in controllers:
		if is_instance_valid(c):
			return c
	return null


func has_controller(c) -> bool:   # без типа: сюда может прийти освобождённый объект
	return is_instance_valid(c) and controllers.has(c)


## Добавить управляющего в конец списка. Повтор и освобождённый объект не добавляются
func add_controller(c) -> void:
	_prune_controllers()
	if is_instance_valid(c) and not controllers.has(c):
		controllers.append(c)


func remove_controller(c) -> void:
	_prune_controllers()
	if is_instance_valid(c):
		controllers.erase(c)


func _prune_controllers() -> void:
	for i in range(controllers.size() - 1, -1, -1):
		if not is_instance_valid(controllers[i]):
			controllers.remove_at(i)


func save_data() -> Dictionary:
	var outs: Array = []
	for o in outputs:
		outs.append(o.save_data())
	return {"id": id, "model": String(model), "enabled": enabled, "estop": estop, "selected": selected, "outputs": outs}
