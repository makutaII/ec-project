class_name PowerScene extends RefCounted

# XX claude-wire W9f (новый файл)
#####################
## Сцена внешнего вида пульта или устройства из конфига (ATTN_23 W9f)
#####################
## Как у вагонов и траков: в настройке объекта (PowerDeviceSetting, `scene`) можно указать сцену с моделью. Сцены нет: корпус и органы
## строятся кодом из примитивов, как раньше. Сцена есть: она заменяет корпус, а ручки, кнопки, лампы и клеммы по-прежнему создаёт код,
## но ставит их на метки сцены, если метка есть. Нет метки: орган встаёт на место по умолчанию (по ширине и высоте модели).
##
## Метки это любые Node3D (обычно Marker3D) с точными именами, положение берётся относительно корня сцены:
##   Body            StaticBody3D корпуса с формой. Нет: корпус получает коробку по габариту мешей сцены
##   Term_<ключ>     клемма с этим ключом (пульт: out_0, out_1…; пульт шины: t1…t8; устройства: in, out, a, b, t1…)
##   Ctl             орган управления устройства (рычаг, кнопка)
##   Ctl_<ключ>      ручка вывода (пульт: out_0…; пульт шины: t1…t8)
##   Btn_estop, Btn_mains, Btn_reset    кнопки пульта
##   Lamp_mains, Lamp_over, Lamp_short  лампы пульта
## Габарит (ширина, высота, глубина) берётся из мешей сцены: от него считаются места по умолчанию.

## Экземпляр сцены или null, если сцены нет или её корень не Node3D
static func instantiate(scene: PackedScene) -> Node3D:
	if scene == null:
		return null
	var n := scene.instantiate() as Node3D
	if n == null:
		push_warning("PowerScene: корень сцены %s не Node3D, сцена не используется" % scene.resource_path)
	return n


## Преобразование узла в системе корня сцены. По цепочке родителей, а не через global_transform: сущность создаёт фабрика
## до того, как она попала в дерево, и global_transform там недоступен
static func _in_root(root: Node3D, node: Node3D) -> Transform3D:
	var t := Transform3D()
	var n: Node = node
	while n != null and n != root:
		var n3 := n as Node3D
		if n3 != null:
			t = n3.transform * t
		n = n.get_parent()
	return t


## Метка по имени или null
static func anchor(root: Node3D, anchor_name: String) -> Node3D:
	if root == null:
		return null
	return root.find_child(anchor_name, true, false) as Node3D


## Положение метки в системе корня сцены, fallback если метки нет
static func local_pos(root: Node3D, anchor_name: String, fallback: Vector3) -> Vector3:
	var a := anchor(root, anchor_name)
	if a == null:
		return fallback
	return _in_root(root, a).origin


static func has_anchor(root: Node3D, anchor_name: String) -> bool:
	return anchor(root, anchor_name) != null


## Габарит мешей сцены в системе её корня. Мешей нет: нулевой AABB
static func bounds(root: Node3D) -> AABB:
	var res := AABB()
	var first := true
	for n in root.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var box: AABB = _in_root(root, mi) * mi.mesh.get_aabb()
		res = box if first else res.merge(box)
		first = false
	return res


## StaticBody3D корпуса: метка Body или новая с коробкой по габариту. Слой столкновений ставится на все тела корпуса
static func ensure_body(root: Node3D, layer: int) -> StaticBody3D:
	var body := anchor(root, "Body") as StaticBody3D
	if body == null:
		var b := bounds(root)
		body = StaticBody3D.new()
		body.name = "Body"
		root.add_child(body)
		var shape := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = b.size if b.size != Vector3.ZERO else Vector3(2, 1, 2)
		shape.shape = box
		shape.position = b.get_center()
		body.add_child(shape)
	body.collision_layer = layer
	body.collision_mask = 0
	return body
