@tool
extends EditorScript

###########################
## Проверка пробуксовки колёс: общий материал (этап K1) и искры (этап K1b)
###########################
## Запуск: открыть файл, File → Run (Ctrl+Shift+X). Сцена и сущность не нужны. Проверяет:
## 1. slip_blend в шейдере колёс объявлен как instance uniform, а в материале .tres значения нет;
## 2. C_Bogie._set_wheel_slip пишет значение в меш своего колеса и не трогает соседнее колесо;
## 3. повторная запись почти того же значения пропускается (порог 0.002), заметное изменение проходит;
## 4. красный цвет пишется в меш только при debug_slip_color, без флага меш чистый;
## 5. ведущие колёса (BogieMath.powered_wheels, ModelRig.driven_of): у паровоза большие колёса, без мотора и с driven = 0 нет;
##    юз заблокированных колёс (slip есть, срыва spin нет) искр не даёт;
## 6. знак «нос вперёд» колеса (вагон задом катится в обратную сторону), искры по ходу вагона задом;
## 7. искры (WheelSparks): нет ниже порога, эмиттер создаётся лениво, ставится в точку касания, разворачивается по ходу,
##    гаснет при остановке, процессный материал общий на колею;
## 7. SparkTuning (F3): порог и количество из настроек, configure применяет числа к уже созданному эмиттеру, ручки F3 есть.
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
	bg.debug_slip_color = true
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

	# 4. Без флага красный цвет в меш не пишется, а пробуксовка колеса запоминается
	bg.debug_slip_color = false
	var mesh_c := MeshInstance3D.new()
	var wheel_c := {"meshes": [mesh_c]}
	bg._set_wheel_slip(wheel_c, 0.5)
	_near(errors, "без флага: пробуксовка запомнена", float(wheel_c.slip), 0.5)
	var raw = mesh_c.get_instance_shader_parameter("slip_blend")
	_check(errors, "без флага: в меше колеса нет значения", raw == null or absf(float(raw)) < 0.0001)

	mesh_a.free()
	mesh_b.free()
	mesh_c.free()
	bg.free()

	_test_powered(errors)
	_test_nose_sign(errors)
	_test_sparks(errors)
	_test_spark_tuning(errors)

	if errors.is_empty():
		print("OK: общий материал колёс, slip_blend у каждого меша свой")
	else:
		print("ОШИБКИ (%d):" % errors.size())
		for e in errors:
			print("  - ", e)


func _test_powered(errors: Array[String]) -> void:
	var none4 := PackedInt32Array([-1, -1, -1, -1])
	var steam := BogieMath.powered_wheels(PackedFloat32Array([0.541, 0.939, 0.939, 0.541]), none4, true)
	_check(errors, "паровоз: малые колёса не ведущие, большие ведущие", steam == [false, true, true, false])
	var diesel := BogieMath.powered_wheels(PackedFloat32Array([0.5, 0.5, 0.5, 0.5]), none4, true)
	_check(errors, "тепловоз: все оси одного радиуса ведущие", diesel == [true, true, true, true])
	var wagon := BogieMath.powered_wheels(PackedFloat32Array([0.5, 0.5]), PackedInt32Array([-1, -1]), false)
	_check(errors, "вагон без мотора: ведущих нет", wagon == [false, false])
	var idler := BogieMath.powered_wheels(PackedFloat32Array([0.9, 0.9, 0.9]), PackedInt32Array([-1, 0, -1]), true)
	_check(errors, "driven = 0 снимает привод у колеса того же радиуса", idler == [true, false, true])
	var forced := BogieMath.powered_wheels(PackedFloat32Array([0.5, 0.9]), PackedInt32Array([1, -1]), true)
	_check(errors, "driven = 1 делает малое колесо ведущим", forced == [true, true])
	var no_motor := BogieMath.powered_wheels(PackedFloat32Array([0.9]), PackedInt32Array([1]), false)
	_check(errors, "driven = 1 без мотора не делает колесо ведущим", no_motor == [false])

	var n := Node3D.new()
	_check(errors, "driven_of: нет признака -1", ModelRig.driven_of(n) == -1)
	n.set_meta(&"extras", {"radius": 0.9})
	_check(errors, "driven_of: extras без driven -1", ModelRig.driven_of(n) == -1)
	n.set_meta(&"extras", {"driven": 0})
	_check(errors, "driven_of: 0", ModelRig.driven_of(n) == 0)
	n.set_meta(&"extras", {"driven": 1.0})
	_check(errors, "driven_of: 1.0", ModelRig.driven_of(n) == 1)
	n.set_meta(&"extras", {"driven": true})
	_check(errors, "driven_of: true", ModelRig.driven_of(n) == 1)
	n.free()

	# Юз заблокированных колёс: проскальзывание есть, срыва нет, искры не создаются
	var bg := C_Bogie.new()
	var pivot := Node3D.new()
	var axle := Node3D.new()
	pivot.add_child(axle)
	var wheel := {"wheel_node": axle, "radius": 0.9, "meshes": []}
	bg._set_wheel_slip(wheel, 0.8, 0.0)
	_near(errors, "юз: проскальзывание запомнено", float(wheel.slip), 0.8)
	_check(errors, "юз: искр нет", wheel.get("sparks") == null)
	pivot.free()
	bg.free()


func _test_nose_sign(errors: Array[String]) -> void:
	var bg := C_Bogie.new()
	var rig := C_Bogie.BogieData.new()
	rig.id = 3
	rig.from_rig = true
	rig.nose_sign = -1.0
	var old := C_Bogie.BogieData.new()
	old.id = 5
	old.nose_sign = -1.0   # у тележки из паспорта узел всегда смотрит по ходу: знак не применяется
	bg.bogies_data.append(rig)
	bg.bogies_data.append(old)
	bg._on_rails = true
	_near(errors, "нос вперёд: колесо узла из модели, вагон задом", bg._nose_sign_of({"bogie": 3}), -1.0)
	_near(errors, "нос вперёд: колесо тележки из паспорта", bg._nose_sign_of({"bogie": 5}), 1.0)
	_near(errors, "нос вперёд: колесо без тележки", bg._nose_sign_of({"bogie": 9}), 1.0)
	rig.nose_sign = 1.0
	_near(errors, "нос вперёд: вагон по носу", bg._nose_sign_of({"bogie": 3}), 1.0)
	rig.nose_sign = -1.0
	bg._on_rails = false
	_near(errors, "нос вперёд: вне рельсов скорости от носа, знак 1", bg._nose_sign_of({"bogie": 3}), 1.0)
	bg.free()


func _test_sparks(errors: Array[String]) -> void:
	var pivot := Node3D.new()
	var axle := Node3D.new()
	axle.position = Vector3(0.0, 0.0, 1.5)
	pivot.add_child(axle)
	var wheel := {"wheel_node": axle, "radius": 0.9, "meshes": []}
	WheelSparks.update(wheel, 0.1, 1.0, 0.875)
	_check(errors, "искры: ниже порога эмиттер не создаётся", wheel.get("sparks") == null)
	WheelSparks.update(wheel, 0.6, 1.0, 0.875)
	var em := wheel.get("sparks") as GPUParticles3D
	_check(errors, "искры: выше порога эмиттер создан ребёнком узла тележки", em != null and em.get_parent() == pivot)
	if em != null:
		_check(errors, "искры: включены", em.emitting)
		_check(errors, "искры: частицы в мировых координатах", not em.local_coords)
		_near(errors, "искры: точка касания по Y", em.position.y, -0.9)
		_near(errors, "искры: точка касания по Z", em.position.z, 1.5)
		_near(errors, "искры: ход вперёд, поворот 0", em.rotation.y, 0.0)
		_check(errors, "искры: доля частиц между 0.25 и 1", em.amount_ratio >= 0.25 and em.amount_ratio <= 1.0)
		WheelSparks.update(wheel, 0.6, -1.0, 0.875)
		_near(errors, "искры: ход назад, поворот на 180°", absf(em.rotation.y), PI)
		_check(errors, "искры: эмиттер один", wheel.get("sparks") == em and pivot.get_child_count() == 2)
		var mat := em.process_material
		var wheel2 := {"wheel_node": axle, "radius": 0.9, "meshes": []}
		WheelSparks.update(wheel2, 0.9, 1.0, 0.875)
		_check(errors, "искры: процессный материал общий на колею", (wheel2.get("sparks") as GPUParticles3D).process_material == mat)
		var wheel3 := {"wheel_node": axle, "radius": 0.9, "meshes": []}
		WheelSparks.update(wheel3, 0.9, 1.0, 1.45)
		_check(errors, "искры: у другой колеи свой материал", (wheel3.get("sparks") as GPUParticles3D).process_material != mat)
		WheelSparks.update(wheel, 0.0, 1.0, 0.875)
		_check(errors, "искры: при остановке гаснут", not em.emitting)
	pivot.free()


func _test_spark_tuning(errors: Array[String]) -> void:
	var t := SparkTuning.new()
	t.threshold = 0.5
	t.amount = 40
	var pivot := Node3D.new()
	var axle := Node3D.new()
	pivot.add_child(axle)
	var wheel := {"wheel_node": axle, "radius": 0.9, "meshes": []}
	WheelSparks.update(wheel, 0.4, 1.0, 0.875, t)
	_check(errors, "настройки: ниже своего порога искр нет", wheel.get("sparks") == null)
	WheelSparks.update(wheel, 0.8, 1.0, 0.875, t)
	var em := wheel.get("sparks") as GPUParticles3D
	_check(errors, "настройки: выше своего порога эмиттер есть", em != null)
	if em != null:
		_check(errors, "настройки: количество частиц 40", em.amount == 40)
		t.amount = 10
		t.size = 0.3
		t.visible_range = 50.0
		t.height = 2.0
		var old_mat := em.process_material
		WheelSparks.configure(em, 0.875, t)
		_check(errors, "configure: количество 10", em.amount == 10)
		_near(errors, "configure: размер искры", (em.draw_pass_1 as QuadMesh).size.x, 0.3)
		_near(errors, "configure: дальность", em.visibility_range_end, 50.0)
		_check(errors, "configure: другая высота вылета даёт другой материал", em.process_material != old_mat)
		var pm := em.process_material as ParticleProcessMaterial
		_near(errors, "configure: направление идёт вверх сильнее", pm.direction.y / pm.direction.z, 2.0)
	pivot.free()
	# Ручки F3 и запись целого поля
	_check(errors, "F3: ручка spark_amount есть", WagonTuning.var_name("spark_amount") == "SparkTuning.amount")
	_check(errors, "F3: ручка spark_height есть", WagonTuning.var_name("spark_height") == "SparkTuning.height")
	var raw := SparkTuning.new()
	WagonTuning._field_set(raw, "amount", 31.6)
	_check(errors, "F3: целое поле принимает float", raw.amount == 32)


func _check(errors: Array[String], name: String, ok: bool) -> void:
	if not ok:
		errors.append(name)


func _near(errors: Array[String], name: String, got: float, want: float, tol := 0.0001) -> void:
	if absf(got - want) > tol:
		errors.append("%s: получили %s, ждали %s" % [name, got, want])
