class_name C_CargoVisual extends C_Visual

## Модель груза. Начало координат сущности это центр основания: модель сдвигается по общей рамке мешей

## Габарит груза, ю
var size := Vector3.ONE


func _on_instance_ready() -> void:
	var box := AABB()
	var first := true
	for m in mesh_nodes:
		if m.mesh == null:
			continue
		var xf := Transform3D.IDENTITY
		var cur: Node = m
		while cur != null and cur != entity:
			if cur is Node3D:
				xf = (cur as Node3D).transform * xf
			cur = cur.get_parent()
		var ab := xf * m.mesh.get_aabb()
		box = ab if first else box.merge(ab)
		first = false
	if first:
		return
	size = box.size
	var c := box.get_center()
	instance.position -= Vector3(c.x, box.position.y, c.z)
