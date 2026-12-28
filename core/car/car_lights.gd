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
		_role_re = RegEx.create_from_string("^(headlight|highbeam|taillight)_[lr]$|^(turn)_(fl|fr|rl|rr)$|^(brake|reverse|marker_f|marker_r|marker_s|fog_f|fog_r|beacon|work|interior)_[1-9][0-9]*$")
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


## Яркости ламп. s: power, on_road, standing, braking, reversing, night, magnet (свет по магниту), turn (-1 влево, 0, 1 вправо), crashed,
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
			"reverse":
				v = 1.0 if s.get("reversing", false) else 0.0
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

## Группы регулировки яркости в инфопанели (порядок строк)
const GAIN_GROUPS: Array[StringName] = [&"head", &"fog", &"turn", &"rear", &"beacon", &"work", &"interior"]
const GAIN_TITLES := {&"head": "Фары и габариты", &"fog": "Противотуманки", &"turn": "Поворотники", &"rear": "Стоп и задний ход",
		&"beacon": "Маяки", &"work": "Рабочий свет", &"interior": "Салон"}


static func gain_group(role: String) -> StringName:
	match family(role):
		"headlight", "highbeam", "taillight", "marker_f", "marker_r", "marker_s":
			return &"head"
		"fog_f", "fog_r":
			return &"fog"
		"brake", "reverse":
			return &"rear"
		"":
			return &""
	return StringName(family(role))


## Плафоны вагона и локомотива по ролям модели (меши): headlight_f, headlight_r (по направлению), taillight*, marker* и
## interior_<n> (ночью), lamp_<n> (по команде). Лампа паспорта с тем же id или anchor_role главнее, для неё ничего не строится
static func build_rolling_stock(parts: PartRegistry, model: Node3D, existing: Array[LightConfig]) -> Array[LightConfig]:
	var res: Array[LightConfig] = []
	if parts == null:
		return res
	var re := RegEx.create_from_string("^(headlight_[fr]|taillight(_[a-z0-9]+)*|marker(_[a-z0-9]+)*|interior_[0-9]+|lamp_[0-9]+)$")
	var nodes: Dictionary = parts.meta_roles()
	for key in nodes:
		var role := String(key)
		var mi := nodes[key] as MeshInstance3D
		if mi == null or mi.mesh == null or re.search(role) == null:
			continue
		if existing.any(func(c: LightConfig) -> bool: return c != null and (String(c.id) == role or String(c.anchor_role) == role)):
			continue
		var c := LightConfig.new()
		c.id = StringName(role)
		c.title = role
		c.kind = LightConfig.Kind.EMISSIVE
		c.anchor_role = StringName(role)
		c.glow_shape = LightConfig.GlowShape.MESH
		c.glow_energy = 3.0
		c.color = RED if role == "headlight_r" or role.begins_with("taillight") or role.begins_with("marker") else WHITE
		_colour_from_model(c, mi)
		if role.begins_with("headlight"):
			c.rule = LightConfig.Rule.DIRECTION
			c.dir_end = LightConfig.End.FRONT if role.ends_with("f") else LightConfig.End.REAR
		elif not role.begins_with("lamp"):
			c.rule = LightConfig.Rule.NIGHT
		res.append(c)
	return res


## Цветное стекло даёт свой цвет; тёмную текстуру подтягиваем по яркости. Свойство light_color на объекте главнее
static func _colour_from_model(c: LightConfig, mi: MeshInstance3D) -> void:
	var lens := lens_color(mi)
	if lens.s > 0.35 and lens.v > 0.15:
		c.color = lens
		c.glow_from_model = true
		c.glow_energy = 3.0 / clampf(lens.v, 0.3, 1.0)
	var own: Variant = _extra(mi, "light_color")
	if own != null:
		c.color = parse_color(own, c.color)
		c.glow_from_model = false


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
		res = _defaults(C_CarVisual.size_of(model))
		if cfg.flags.has(&"trailer"):   # у прицепа нет фар и передних поворотников
			for i in range(res.size() - 1, -1, -1):
				if String(res[i].id) in ["headlight_l", "headlight_r", "turn_fl", "turn_fr"]:
					res.remove_at(i)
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
		c.glow_shape = LightConfig.GlowShape.MESH   # светится сам плафон, шарик не создаётся
		_colour_from_model(c, mi)   # прозрачное или белое стекло: остаётся цвет по роли
	else:
		var own: Variant = _extra(node, "light_color")   # свой цвет из Blender
		if own != null:
			c.color = parse_color(own, c.color)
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


## Средний цвет плафона: текстура в серединах треугольников (UV), умноженная на цвет материала
static func lens_color(mi: MeshInstance3D) -> Color:
	var sum := Vector3.ZERO
	var count := 0
	for i in mi.mesh.get_surface_count():
		var m := mi.get_active_material(i) as BaseMaterial3D
		if m == null:
			continue
		var tint := m.albedo_color
		var img: Image = m.albedo_texture.get_image() if m.albedo_texture != null else null
		if img == null or img.is_empty() or (img.is_compressed() and img.decompress() != OK):
			sum += Vector3(tint.r, tint.g, tint.b)
			count += 1
			continue
		var arrays := mi.mesh.surface_get_arrays(i)
		if arrays[Mesh.ARRAY_TEX_UV] == null:
			continue
		var uv: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
		var idx := PackedInt32Array()
		if arrays[Mesh.ARRAY_INDEX] != null:
			idx = arrays[Mesh.ARRAY_INDEX]
		var corners := idx.size() if not idx.is_empty() else uv.size()
		for t in range(0, corners - 2, 3):
			var p := Vector2.ZERO
			for k in 3:
				p += uv[idx[t + k] if not idx.is_empty() else t + k] / 3.0
			var px := img.get_pixel(int(fposmod(p.x, 1.0) * (img.get_width() - 1)), int(fposmod(p.y, 1.0) * (img.get_height() - 1)))
			sum += Vector3(px.r * tint.r, px.g * tint.g, px.b * tint.b)
			count += 1
	if count == 0:
		return Color.WHITE
	sum /= count
	return Color(sum.x, sum.y, sum.z)


## Custom Property узла (glTF extras) или null
static func _extra(node: Node, key: String) -> Variant:
	var ex: Variant = node.get_meta(&"extras", {})
	return ex.get(key) if ex is Dictionary else null


## Цвет из строки «#ff0000», «red» или списка [r, g, b] (свойство цвета Blender)
static func parse_color(v: Variant, fallback: Color) -> Color:
	if v is Array and v.size() >= 3:
		return Color(float(v[0]), float(v[1]), float(v[2]))
	return Color.from_string(str(v), fallback)


static func _defaults(size: Vector3) -> Array[LightConfig]:
	var y := size.y * 0.45
	var x := size.x * 0.34
	var side := size.x * 0.47
	var z := size.z * 0.5 + 0.02
	var places := {"headlight_l": Vector3(-x, y, -z), "headlight_r": Vector3(x, y, -z), "taillight_l": Vector3(-x, y, z), "taillight_r": Vector3(x, y, z),
			"turn_fl": Vector3(-side, y, -z), "turn_fr": Vector3(side, y, -z), "turn_rl": Vector3(-side, y, z), "turn_rr": Vector3(side, y, z),
			"reverse_1": Vector3(0.0, y, z)}
	var res: Array[LightConfig] = []
	for role in places:
		var c := _make(role)
		c.position = places[role]
		if c.kind == LightConfig.Kind.SPOT:
			c.rotation_deg = Vector3(-6.0, 0.0, 0.0)
		res.append(c)
	return res
