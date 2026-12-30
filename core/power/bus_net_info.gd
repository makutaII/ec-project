class_name BusNetInfo extends RefCounted

# XX claude-car CS4f (новый файл)
#####################
## Сведения о шине аксессуаров объекта для вкладки «Сеть» (ATTN_28 CS4f-4, ATTN_23)
#####################
## Какая шина питает объект, сколько на ней нагрузки и сколько из этого берёт сам объект. Шины две разновидности:
##   общая PGM.bus (фонари, лампы домов и локомотивов, навесы дороги без контроллера, пульт шины): нагрузка PGM.bus_total_a(), предел PGM.bus.i_max;
##   шина контроллера дорог (C_RoadController.bus): навесы подключённых к нему сегментов, предел i_max контроллера.
## `of(entity)` пуст, если объект ни на какой шине не стоит (трак, локомотив без ламп на шине, сегмент дороги без навесов).
## Нагрузка считается по правилу load_for_lights (D7): без него токи нулевые, флаг `counted` ложен.

## Сведения об объекте. Ключи: name (какая шина), state (запитана, выключена, отключена защитой, нет сети, контроллер не найден), powered,
## load_a, limit_a (А), count (сколько потребителей на шине), own_w (Вт, вклад объекта), counted (нагрузка считается правилом)
static func of(e: Entity) -> Dictionary:
	if e == null or e.has_comp(C_Ghost):
		return {}
	var ctl := e.get_comp(C_RoadController) as C_RoadController
	if ctl != null:
		return _controller_bus(ctl, 0.0)
	var host := e.get_comp(C_RoadDevices) as C_RoadDevices
	if host != null and host.holders().is_empty():
		return {}   # голый сегмент: на шине не стоит (хозяин навесов в списке потребителей PGM.bus есть всегда)
	if host != null:
		var id := host.effective_controller_id()
		if id > 0:
			var c := host.controller()
			if c == null:
				return {"name": "контроллер %d" % id, "state": "контроллер не найден", "powered": false, "load_a": 0.0, "limit_a": 0.0, "count": 0, "own_w": 0.0, "counted": PGM.load_for_lights}
			return _controller_bus(c, host.device_watts())
		var info := _common_bus(host.device_watts())
		if info["powered"] and not PGM.bus_powered_for(e):
			info["state"] = "нет провода от шины"
			info["powered"] = false
		return info
	var own := 0.0
	var member := e.has_comp(C_BusSource)
	for c in PGM.bus.consumers:
		if is_instance_valid(c) and c.get("entity") == e:
			own += float(c.bus_watts())
			member = true
	if not member:
		return {}
	return _common_bus(own)


static func _controller_bus(c: C_RoadController, own_w: float) -> Dictionary:
	return {"name": "контроллер %d" % c.ctrl_id, "state": _bus_state(c.bus), "powered": c.powered(), "load_a": c.bus.load_a, "limit_a": c.bus.i_max,
			"count": c.connected_count(), "own_w": own_w, "counted": PGM.load_for_lights}


static func _common_bus(own_w: float) -> Dictionary:
	var count := 0
	for c in PGM.bus.consumers:
		if not is_instance_valid(c):
			continue
		var ent := c.get("entity") as Entity
		if ent == null or ent.has_comp(C_Ghost):
			continue
		if c is C_RoadDevices and (c as C_RoadDevices).effective_controller_id() > 0:
			continue
		if c is C_RoadDevices and (c as C_RoadDevices).holders().is_empty():
			continue
		count += 1
	return {"name": "общая", "state": _bus_state(PGM.bus), "powered": PGM.bus_powered(), "load_a": PGM.bus_total_a(), "limit_a": PGM.bus.i_max,
			"count": count, "own_w": own_w, "counted": PGM.load_for_lights}


static func _bus_state(b: AccessoryBus) -> String:
	if b.tripped:
		return "отключена защитой"
	if not b.enabled:
		return "выключена"
	if not b.powered(PGM.mains, PGM.rules.supply_required):
		return "нет сети"
	return "запитана"


## Текст для вкладки «Сеть»: строки с шиной, нагрузкой, числом потребителей и вкладом объекта
static func text_of(info: Dictionary) -> String:
	if info.is_empty():
		return ""
	var lines: PackedStringArray = []
	lines.append("Шина аксессуаров: %s, %s" % [info["name"], info["state"]])
	var limit: float = info["limit_a"]
	var load_a: float = info["load_a"]
	if limit > 0.0:
		lines.append("Нагрузка шины: %.2f А из %.2f А (%d%%)" % [load_a, limit, roundi(load_a / limit * 100.0)])
	lines.append("Подключено потребителей: %d" % int(info["count"]))
	var own_w: float = info["own_w"]
	if own_w > 0.0:
		var own_a := own_w / AccessoryBus.VOLTS
		var share := ""
		if limit > 0.0:
			share = ", %d%% предела" % roundi(own_a / limit * 100.0)
		lines.append("Этот объект: %.2f Вт, %.2f А%s" % [own_w, own_a, share])
	if not bool(info["counted"]):
		lines.append("Нагрузка не считается: правило расчёта нагрузки шины выключено")
	return "\n".join(lines)
