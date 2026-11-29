@tool
extends EditorScript

###########################
## Проверка общего материала пробуксовки колёс (паровоз: этап K1)
###########################
## Запуск: открыть файл, File → Run (Ctrl+Shift+X). Сцена и сущность не нужны. Проверяет:
## 1. slip_blend в шейдере колёс объявлен как instance uniform, а в материале .tres значения нет;
## 2. C_Bogie._set_wheel_slip пишет значение в меш своего колеса и не трогает соседнее колесо;
## 3. повторная запись почти того же значения пропускается (порог 0.002), заметное изменение проходит.
## Итог в Output: «OK» или список ошибок.


func _run() -> void:
	var errors: Array[String] = []

	# 1. Шейдер и материал
	var mat := load("res://core/visual/materials/shader_wheel01_material.tres") as ShaderMaterial
	_check(errors, "материал колёс загружается", mat != null)
	if mat != null:
		_check(errors, "в шейдере slip_blend это instance uniform", mat.shader.code.contains("instance uniform float slip_blend"))
		_check(errors, "в .tres нет значения slip_blend (оно у каждого меша своё)", mat.get_shader_parameter("slip_blend") == null)

	# 2. Запись в разные колёса
	var bg := C_Bogie.new()
	var mesh_a := MeshInstance3D.new()
	var mesh_b := MeshInstance3D.new()
	var wheel_a := {"meshes": [mesh_a]}
	var wheel_b := {"meshes": [mesh_b]}
	bg._set_wheel_slip(wheel_a, 0.7)
	_near(errors, "колесо A: значение в меше", float(mesh_a.get_instance_shader_parameter("slip_blend")), 0.7)
	var other = mesh_b.get_instance_shader_parameter("slip_blend")
	_check(errors, "колесо B не получило чужое значение", other == null or absf(float(other)) < 0.0001)
	bg._set_wheel_slip(wheel_b, 0.2)
	_near(errors, "колесо B: своё значение", float(mesh_b.get_instance_shader_parameter("slip_blend")), 0.2)
	_near(errors, "колесо A после записи в B: прежнее значение", float(mesh_a.get_instance_shader_parameter("slip_blend")), 0.7)

	# 3. Порог повторной записи
	bg._set_wheel_slip(wheel_a, 0.7005)
	_near(errors, "малое изменение пропущено", float(wheel_a.slip), 0.7)
	bg._set_wheel_slip(wheel_a, 0.0)
	_near(errors, "сброс в ноль проходит", float(mesh_a.get_instance_shader_parameter("slip_blend")), 0.0)

	mesh_a.free()
	mesh_b.free()
	bg.free()

	if errors.is_empty():
		print("OK: общий материал колёс, slip_blend у каждого меша свой")
	else:
		print("ОШИБКИ (%d):" % errors.size())
		for e in errors:
			print("  - ", e)


func _check(errors: Array[String], name: String, ok: bool) -> void:
	if not ok:
		errors.append(name)


func _near(errors: Array[String], name: String, got: float, want: float, tol := 0.0001) -> void:
	if absf(got - want) > tol:
		errors.append("%s: получили %s, ждали %s" % [name, got, want])
