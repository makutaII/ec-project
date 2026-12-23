class_name CarLights extends RefCounted

########################
## Свет машины: лампы по ролям модели и правила их яркости (ATTN_28 §28.4). Чистая логика без нод, кроме чтения узла плафона.
########################
## Роль это id лампы и LightConfig: headlight_l, taillight_r, beacon_2 и так далее (список в tools/blender/CHEATSHEET_ROAD.md).
## Семейство это роль без стороны и номера; группа это то, что игрок включает в инфопанели машины.

enum Mode { AUTO, ON, OFF }

const GROUPS: Array[StringName] = [&"head", &"high", &"fog", &"beacon", &"work", &"interior", &"hazard"]
const GROUP_TITLES := {&"head": "Фары и габариты", &"high": "Дальний свет", &"fog": "Противотуманки", &"beacon": "Маяки",
		&"work": "Рабочий свет", &"interior": "Салон", &"hazard": "Аварийка"}
## Яркости 0..1: ближний, задний габарит, габаритные огни
const LOW := 0.6
const TAIL := 0.35
const MARKER := 0.6
const BLINK_HZ := 1.5
const BEACON_HZ := 2.5

const WHITE := Color(1.0, 0.95, 0.8)
const RED := Color(1.0, 0.08, 0.04)
const ORANGE := Color(1.0, 0.55, 0.05)
const BLUE := Color(0.15, 0.35, 1.0)

static var _role_re: RegEx


## Семейство роли или "" для роли не света
static func family(role: String) -> String:
	if _role_re == null:
		_role_re = RegEx.create_from_string("^(headlight|highbeam|taillight)_[lr]$|^(turn)_(fl|fr|rl|rr)$|^(brake|marker_f|marker_r|marker_s|fog_f|fog_r|beacon|work|interior)_[1-9][0-9]*$")
	var m := _role_re.search(role)
	if m == null:
		return ""
	for i in [1, 2, 4]:
		if m.get_string(i) != "":
			return m.get_string(i)
	return ""


## Группы переключателей, которые есть смысл показывать машине с такими ролями
static func groups_of(roles: Array) -> Array[StringName]:
	var have := {}
	for r in roles:
		var f := family(String(r))
		match f:
			"headlight", "taillight", "marker_f", "marker_r", "marker_s":
				have[&"head"] = true
				if f == "headlight":
					have[&"high"] = true
			"highbeam":
				have[&"high"] = true
			"fog_f", "fog_r":
				have[&"fog"] = true
			"turn":
				have[&"hazard"] = true
			"beacon", "work", "interior":
				have[StringName(f)] = true
	var res: Array[StringName] = []
	for g in GROUPS:
		if have.has(g):
			res.append(g)
	return res


## Яркости ламп. s: power, on_road, standing, braking, night, magnet (свет по магниту), turn (-1 влево, 0, 1 вправо), crashed,
## emergency, bus, headlights, brake_lights, turn_signals (устройство «Свет»), modes {группа: Mode}. t: время, с (мигание)
static func levels(roles: Array, s: Dictionary, t: float) -> Dictionary:
	var res := {}
	var modes: Dictionary = s.get("modes", {})
	var dark: bool = s.get("on_road", false) and (s.get("night", false) or s.get("magnet", false))
	var head := _on(modes, &"head", dark) and bool(s.get("headlights", true))
	var high := _on(modes, &"high", false)
	var fog := _on(modes, &"fog", false)
	var work := _on(modes, &"work", false)
	var beacon := _on(modes, &"beacon", s.get("on_road", false) and s.get("emergency", false))
	var interior := _on(modes, &"interior", s.get("night", false) and s.get("bus", false) and s.get("standing", false))
	var hazard := _on(modes, &"hazard", s.get("crashed", false))
	var braking: bool = s.get("braking", false) and bool(s.get("brake_lights", true))
	var turn: int = s.get("turn", 0)
	var has_high := false
	for r in roles:
		has_high = has_high or family(String(r)) == "highbeam"
	var blink := fposmod(t * BLINK_HZ, 1.0) < 0.5
	var beacon_a := fposmod(t * BEACON_HZ, 1.0) < 0.5
	for r in roles:
		var role := String(r)
		var v := 0.0
		match family(role):
			"headlight":
				if high and not has_high:
					v = 1.0
				elif head or high:
					v = LOW
			"highbeam":
				v = 1.0 if high else 0.0
			"taillight":
				v = 1.0 if braking else (TAIL if head else 0.0)
			"brake":
				v = 1.0 if braking else 0.0
			"marker_f", "marker_r", "marker_s":
				v = MARKER if head else 0.0
			"fog_f", "fog_r":
				v = 1.0 if fog else 0.0
			"turn":
				var side := -1 if role.ends_with("l") else 1
				var signal_on: bool = hazard or (turn == side and bool(s.get("turn_signals", true)))
				v = 1.0 if signal_on and blink else 0.0
			"beacon":
				var odd := int(role.get_slice("_", 1)) % 2 == 1
				v = 1.0 if beacon and beacon_a == odd else 0.0
			"work":
				v = 1.0 if work else 0.0
			"interior":
				v = 1.0 if interior else 0.0
		res[StringName(role)] = v if s.get("power", true) else 0.0
	return res


static func _on(modes: Dictionary, group: StringName, auto_value: bool) -> bool:
	match int(modes.get(group, Mode.AUTO)):
		Mode.ON:
			return true
		Mode.OFF:
			return false
	return auto_value


# ==========================================
# Паспорта ламп
# ==========================================

## Лампы машины: по узлам модели с ролями света; если таких ролей нет, фары, фонари и поворотники по габаритам паспорта.
## CarConfig.lights заменяет лампу с тем же id и добавляет новые
static func build(cfg: CarConfig, parts: PartRegistry, model: Node3D) -> Array[LightConfig]:
	var res: Array[LightConfig] = []
	var nodes: Dictionary = parts.meta_roles() if parts != null else {}
	var emergency := cfg.flags.has(&"emergency")
	for role in nodes:
		if family(String(role)) != "":
			res.append(_from_node(String(role), nodes[role], model, emergency))
	if res.is_empty():
		res = _defaults(cfg)
	for extra in cfg.lights:
		if extra == null:
			continue
		var found := false
		for i in res.size():
			if res[i].id == extra.id:
				res[i] = extra
				found = true
		if not found:
			res.append(extra)
	return res


static func _make(role: String, emergency := false) -> LightConfig:
	var c := LightConfig.new()
	var f := family(role)
	c.id = StringName(role)
	c.title = role
	c.kind = LightConfig.Kind.EMISSIVE
	c.glow_shape = LightConfig.GlowShape.SPHERE
	c.glow_size = 0.3
	c.glow_energy = 3.0
	c.fade_time = 0.08
	c.power_source = LightConfig.LightSupply.NONE
	c.color = WHITE
	match f:
		"taillight", "brake", "marker_r", "fog_r":
			c.color = RED
		"turn", "marker_s":
			c.color = ORANGE
		"beacon":
			c.color = BLUE if emergency else ORANGE
			c.kind = LightConfig.Kind.OMNI
			c.light_range = 8.0
			c.energy = 1.5
		"headlight":
			c.kind = LightConfig.Kind.SPOT
			c.light_range = 20.0
			c.energy = 1.5
			c.spot_angle = 30.0
	return c


static func _from_node(role: String, node: Node3D, model: Node3D, emergency: bool) -> LightConfig:
	var c := _make(role, emergency)
	c.anchor_role = StringName(role)
	var mi := node as MeshInstance3D
	if mi != null and mi.mesh != null:
		var box := mi.mesh.get_aabb()
		c.position = box.get_center()   # у плафона-меша origin может быть не на лампе
		c.glow_size = clampf(box.get_longest_axis_size(), 0.15, 0.4)
	# Лампа смотрит по ходу машины (фары чуть вниз), как бы ни был повёрнут узел в модели
	var basis := Basis.IDENTITY
	var n: Node = node
	while n != null and n != model:
		if n is Node3D:
			basis = (n as Node3D).basis.orthonormalized() * basis
		n = n.get_parent()
	var tilt := Basis(Vector3.RIGHT, deg_to_rad(-6.0 if c.kind == LightConfig.Kind.SPOT else 0.0))
	c.rotation_deg = (basis.inverse() * tilt).get_euler() * (180.0 / PI)
	return c


static func _defaults(cfg: CarConfig) -> Array[LightConfig]:
	var y := cfg.wheel_radius + (cfg.height - cfg.wheel_radius) * 0.3
	var x := cfg.width * 0.34
	var side := cfg.width * 0.47
	var z := cfg.length * 0.5 + 0.02
	var places := {"headlight_l": Vector3(-x, y, -z), "headlight_r": Vector3(x, y, -z), "taillight_l": Vector3(-x, y, z), "taillight_r": Vector3(x, y, z),
			"turn_fl": Vector3(-side, y, -z), "turn_fr": Vector3(side, y, -z), "turn_rl": Vector3(-side, y, z), "turn_rr": Vector3(side, y, z)}
	var res: Array[LightConfig] = []
	for role in places:
		var c := _make(role)
		c.position = places[role]
		if c.kind == LightConfig.Kind.SPOT:
			c.rotation_deg = Vector3(-6.0, 0.0, 0.0)
		res.append(c)
	return res
