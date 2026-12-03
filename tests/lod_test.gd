@tool
extends EditorScript

###########################
## Проверка яруса детализации поезда (этап LOD): TrainLod, C_TrainVisual.detail_near, QualityPreset.train_detail_range
###########################
## Запуск: открыть файл, File → Run (Ctrl+Shift+X). Сцена и сущность не нужны. Проверяет:
## 1. гистерезис яруса (переход в дальний на дальности + 15%, обратно на дальности - 15%), порог 0 это всегда близкий;
## 2. visibility_range_end у мешей узла и вложенных (детали привода) и снятие ограничения;
## 3. пороги качества: Low 60, Medium 120, High 200;
## 4. C_TrainVisual: ярус по умолчанию близкий, сигнал при смене, отладочный lod_off держит близкий;
## 5. дальний ярус не двигает привод (C_Mechanisms) и не вращает колёса (C_Bogie), искры гасятся;
## 6. общий выключатель яруса (TrainLod.enabled): порог 0, ярус возвращается в близкий;
## 7. подвеска кузова: вблизи считается, вдали входы гасятся, спящая не будится (TrainLod.suspension_step).
## Итог в Output: «OK» или список ошибок.


func _run() -> void:
	var errors: Array[String] = []
	_test_near(errors)
	_test_range(errors)
	_test_quality(errors)
	_test_visual(errors)
	_test_far_skips(errors)
	_test_switch(errors)
	_test_suspension(errors)
	if errors.is_empty():
		print("OK: ярус детализации поезда")
	else:
		print("ОШИБКИ (%d):" % errors.size())
		for e in errors:
			print("  - ", e)


func _test_near(errors: Array[String]) -> void:
	_check(errors, "ярус: близкий остаётся до порога + 15%", TrainLod.near(true, 110.0, 100.0))
	_check(errors, "ярус: близкий уходит дальше порога + 15%", not TrainLod.near(true, 120.0, 100.0))
	_check(errors, "ярус: дальний остаётся до порога - 15%", not TrainLod.near(false, 90.0, 100.0))
	_check(errors, "ярус: дальний возвращается ближе порога - 15%", TrainLod.near(false, 80.0, 100.0))
	_check(errors, "ярус: порог 0, всегда близкий", TrainLod.near(false, 9999.0, 0.0))
	_check(errors, "ярус: порог меньше 0, всегда близкий", TrainLod.near(true, 9999.0, -5.0))


func _test_range(errors: Array[String]) -> void:
	var root := Node3D.new()
	var a := MeshInstance3D.new()
	var b := MeshInstance3D.new()
	root.add_child(a)
	a.add_child(b)   # вложенный меш (деталь привода из нескольких узлов)
	TrainLod.apply_range(root, 100.0)
	_near(errors, "дальность: у меша", a.visibility_range_end, 100.0)
	_near(errors, "дальность: у вложенного меша", b.visibility_range_end, 100.0)
	_near(errors, "дальность: запас гистерезиса 15%", a.visibility_range_end_margin, 15.0)
	_check(errors, "дальность: без плавного растворения", a.visibility_range_fade_mode == GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED)
	TrainLod.apply_range(root, 0.0)
	_near(errors, "дальность: ограничение снято", a.visibility_range_end, 0.0)
	_near(errors, "дальность: запас снят", b.visibility_range_end_margin, 0.0)
	root.free()


func _test_quality(errors: Array[String]) -> void:
	var low := load("res://data/graphics/quality/low.tres") as QualityPreset
	var med := load("res://data/graphics/quality/medium.tres") as QualityPreset
	var high := load("res://data/graphics/quality/high.tres") as QualityPreset
	_check(errors, "качество: файлы пресетов загружаются", low != null and med != null and high != null)
	if low != null and med != null and high != null:
		_near(errors, "качество: Low 60", low.train_detail_range, 60.0)
		_near(errors, "качество: Medium 120", med.train_detail_range, 120.0)
		_near(errors, "качество: High 200", high.train_detail_range, 200.0)


func _test_visual(errors: Array[String]) -> void:
	var tv := C_TrainVisual.new()
	_check(errors, "C_TrainVisual: по умолчанию близкий ярус", tv.detail_near)
	var seen := []
	tv.detail_changed.connect(func(n): seen.append(n))
	tv._set_detail(false)
	_check(errors, "C_TrainVisual: ярус сменился на дальний", not tv.detail_near)
	_check(errors, "C_TrainVisual: сигнал при смене", seen == [false])
	tv._set_detail(false)
	_check(errors, "C_TrainVisual: тот же ярус сигнала не шлёт", seen.size() == 1)
	tv.lod_off = true
	_check(errors, "C_TrainVisual: lod_off возвращает близкий ярус", tv.detail_near and seen == [false, true])
	tv.update_detail()
	_check(errors, "C_TrainVisual: при lod_off пересчёт держит близкий", tv.detail_near)
	tv.free()


func _test_far_skips(errors: Array[String]) -> void:
	var far := C_TrainVisual.new()
	far._set_detail(false)
	# Привод: дальний ярус не двигает механизм
	var mech := C_Mechanisms.new()
	var m := C_Mechanisms.Mech.new()
	m.cfg = MechanismConfig.new()
	m.t = 0.3
	mech._phase_mechs.append(m)
	mech._tv_ref = far
	mech._update_phase()
	_near(errors, "привод: дальний ярус не двигает позу", m.t, 0.3)
	# Колёса: дальний ярус не вращает и гасит искры
	var bg := C_Bogie.new()
	var pivot := Node3D.new()
	var axle := Node3D.new()
	pivot.add_child(axle)
	var wheel := {"wheel_node": axle, "radius": 0.9, "meshes": []}
	bg.wheel_nodes.append(wheel)
	bg._tv_ref = far
	bg.wheel_rotate(0.016)
	_check(errors, "колёса: дальний ярус не вращает", not wheel.has("angle") and axle.rotation == Vector3.ZERO)
	_check(errors, "колёса: дальний ярус гасит искры один раз", bg._lod_idle and float(wheel.get("slip", -1.0)) == 0.0)
	pivot.free()
	bg.free()
	mech.free()
	far.free()


func _test_switch(errors: Array[String]) -> void:
	# В редакторе менеджер графики не работает: доступ к качеству безопасный, порог 0 (всегда близкий)
	_check(errors, "качество: без работающего менеджера графики пресета нет", QualityPreset.current() == null)
	_near(errors, "качество: порог яруса без менеджера 0", TrainLod.quality_range(), 0.0)
	var saved := TrainLod.enabled
	TrainLod.enabled = true
	_near(errors, "выключатель: включён, порог как в качестве", TrainLod.effective_range(120.0), 120.0)
	TrainLod.enabled = false
	_near(errors, "выключатель: выключен, порог 0 (всегда близкий)", TrainLod.effective_range(120.0), 0.0)
	_check(errors, "выключатель: выключен, дальнее расстояние остаётся близким", TrainLod.near(false, 9999.0, TrainLod.effective_range(120.0)))
	TrainLod.enabled = saved


func _test_suspension(errors: Array[String]) -> void:
	_check(errors, "подвеска: близко считается", TrainLod.suspension_step(true, false) == TrainLod.Susp.RUN)
	_check(errors, "подвеска: близко и в покое тоже считается (стык, разгон)", TrainLod.suspension_step(true, true) == TrainLod.Susp.RUN)
	_check(errors, "подвеска: далеко и качается, входы гасим", TrainLod.suspension_step(false, false) == TrainLod.Susp.DECAY)
	_check(errors, "подвеска: далеко и спит, не будим", TrainLod.suspension_step(false, true) == TrainLod.Susp.SKIP)
	# Шасси без C_TrainVisual: ярус близкий
	var chs := C_Chassis.new()
	_check(errors, "шасси: без C_TrainVisual ярус близкий", chs._lod_near())
	var far := C_TrainVisual.new()
	far._set_detail(false)
	chs._tv_ref = far
	_check(errors, "шасси: дальний ярус читается", not chs._lod_near())
	far.free()
	chs.free()


func _check(errors: Array[String], name: String, ok: bool) -> void:
	if not ok:
		errors.append(name)


func _near(errors: Array[String], name: String, got: float, want: float, tol := 0.0001) -> void:
	if absf(got - want) > tol:
		errors.append("%s: получили %s, ждали %s" % [name, got, want])
