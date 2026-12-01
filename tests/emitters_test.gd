@tool
extends EditorScript

###########################
## Проверка дыма и пара локо (этап K3): EmitterConfig, C_Emitters, качество, F3, паспорт loco_blue_baby
###########################
## Запуск: открыть файл, File → Run (Ctrl+Shift+X). Сцена и сущность не нужны. Проверяет:
## 1. сила излучателя по правилам THROTTLE, ALWAYS, STARTING (C_Emitters.level_of);
## 2. узел частиц из конфига: количество с учётом качества, позиция, время жизни, дальность, общий квадрат, ноль качества прячет узел;
## 3. QualityPreset.emitter_scale: low 0, medium 0.5, high 1;
## 4. ручки F3 (em<i>_...) и запись компоненты вектора в конфиг;
## 5. паспорт loco_blue_baby: три излучателя и EmittersSetting в компонентах.
## Итог в Output: «OK» или список ошибок.


func _run() -> void:
	var errors: Array[String] = []
	_test_levels(errors)
	_test_node(errors)
	_test_quality(errors)
	_test_tuning(errors)
	_test_passport(errors)
	if errors.is_empty():
		print("OK: дым и пар (правила, узел, качество, F3, паспорт)")
	else:
		print("ОШИБКИ (%d):" % errors.size())
		for e in errors:
			print("  - ", e)


func _test_levels(errors: Array[String]) -> void:
	var smoke := EmitterConfig.new()   # THROTTLE, idle 0.25
	_near(errors, "труба: нет питания, нет дыма", C_Emitters.level_of(smoke, 0.5, false, 0.0), 0.0)
	_near(errors, "труба: холостой ход", C_Emitters.level_of(smoke, 0.0, true, 0.0), 0.25)
	_near(errors, "труба: полная тяга", C_Emitters.level_of(smoke, 1.0, true, 20.0), 1.0)
	_near(errors, "труба: половина тяги", C_Emitters.level_of(smoke, 0.5, true, 5.0), 0.625)
	var always := EmitterConfig.new()
	always.drive = EmitterConfig.Drive.ALWAYS
	_near(errors, "всегда: сила 1 без питания", C_Emitters.level_of(always, 0.0, false, 0.0), 1.0)
	var cyl := EmitterConfig.new()
	cyl.drive = EmitterConfig.Drive.STARTING
	cyl.speed_cutoff = 10.0
	_near(errors, "краны: нет тяги, нет пара", C_Emitters.level_of(cyl, 0.0, true, 0.0), 0.0)
	_near(errors, "краны: трогание, полный пар", C_Emitters.level_of(cyl, 0.5, true, 0.0), 1.0)
	_near(errors, "краны: на полпути слабее", C_Emitters.level_of(cyl, 1.0, true, 5.0), 0.5)
	_near(errors, "краны: выше предела скорости нет пара", C_Emitters.level_of(cyl, 1.0, true, 10.0), 0.0)
	_near(errors, "краны: нет питания, нет пара", C_Emitters.level_of(cyl, 1.0, false, 0.0), 0.0)


func _test_node(errors: Array[String]) -> void:
	var cfg := EmitterConfig.new()
	cfg.id = &"chimney"
	cfg.position = Vector3(0.0, 3.9, -6.0)
	cfg.amount = 40
	cfg.lifetime = 2.5
	cfg.visible_range = 90.0
	cfg.direction = Vector3(0.0, 2.0, 0.0)
	var n := C_Emitters.make_node(cfg, 0.5)
	_check(errors, "узел: количество умножено на качество (20)", n.amount == 20)
	_near(errors, "узел: время жизни", n.lifetime, 2.5)
	_near(errors, "узел: высота", n.position.y, 3.9)
	_near(errors, "узел: дальность", n.visibility_range_end, 90.0)
	_check(errors, "узел: частицы в мировых координатах", not n.local_coords)
	_check(errors, "узел: не излучает до команды", not n.emitting)
	var pm := n.process_material as ParticleProcessMaterial
	_check(errors, "узел: процессный материал есть", pm != null)
	if pm != null:
		_near(errors, "узел: направление нормировано", pm.direction.length(), 1.0)
		_near(errors, "узел: направление вверх", pm.direction.y, 1.0)
	var n2 := C_Emitters.make_node(cfg, 1.0)
	_check(errors, "узел: квадрат общий на все излучатели", n.draw_pass_1 == n2.draw_pass_1)
	_check(errors, "узел: полное качество, 40 частиц", n2.amount == 40)
	C_Emitters.apply_config(n2, cfg, 0.0)
	_check(errors, "узел: качество 0 прячет узел", not n2.visible)
	_check(errors, "узел: при качестве 0 остаётся хотя бы одна частица", n2.amount >= 1)
	cfg.amount = 100
	C_Emitters.apply_config(n, cfg, 0.5)
	_check(errors, "apply_config: новое количество 50", n.amount == 50)
	n.free()
	n2.free()


func _test_quality(errors: Array[String]) -> void:
	var low := load("res://data/graphics/quality/low.tres") as QualityPreset
	var med := load("res://data/graphics/quality/medium.tres") as QualityPreset
	var high := load("res://data/graphics/quality/high.tres") as QualityPreset
	_check(errors, "качество: файлы пресетов загружаются", low != null and med != null and high != null)
	if low != null and med != null and high != null:
		_near(errors, "качество: Low без дыма", low.emitter_scale, 0.0)
		_near(errors, "качество: Medium половина", med.emitter_scale, 0.5)
		_near(errors, "качество: High полный", high.emitter_scale, 1.0)


func _test_tuning(errors: Array[String]) -> void:
	_check(errors, "F3: ручка em1_position_z", WagonTuning.var_name("em1_position_z") == "EmitterConfig[1].position.z")
	_check(errors, "F3: ручка em0_amount", WagonTuning.var_name("em0_amount") == "EmitterConfig[0].amount")
	var cfg := EmitterConfig.new()
	WagonTuning._field_set(cfg, "position:y", 4.5)
	_near(errors, "F3: запись компоненты позиции", cfg.position.y, 4.5)
	WagonTuning._field_set(cfg, "amount", 31.6)
	_check(errors, "F3: целое поле принимает float", cfg.amount == 32)
	var keys := 0
	for p in WagonTuning.params():
		if String(p.key).begins_with("em"):
			keys += 1
	_check(errors, "F3: ручек излучателей %d" % (WagonTuning.EMIT_SLOTS * WagonTuning._EMIT_SPINS.size()), keys == WagonTuning.EMIT_SLOTS * WagonTuning._EMIT_SPINS.size())


func _test_passport(errors: Array[String]) -> void:
	var es := load("res://data/trains/objects/loco_blue_baby.tres")
	_check(errors, "паспорт: loco_blue_baby загружается", es != null)
	if es == null:
		return
	var cfg: WagonConfig
	var has_setting := false
	for c in es.components:
		if c is EmittersSetting:
			has_setting = true
		if c != null and c.get("object_config") is WagonConfig:
			cfg = c.object_config
	_check(errors, "паспорт: EmittersSetting среди компонентов", has_setting)
	_check(errors, "паспорт: WagonConfig найден", cfg != null)
	if cfg != null:
		_check(errors, "паспорт: три излучателя", cfg.emitters.size() == 3)
		if cfg.emitters.size() == 3:
			_check(errors, "паспорт: труба THROTTLE", cfg.emitters[0].id == &"chimney" and cfg.emitters[0].drive == EmitterConfig.Drive.THROTTLE)
			_check(errors, "паспорт: краны STARTING", cfg.emitters[1].drive == EmitterConfig.Drive.STARTING and cfg.emitters[2].drive == EmitterConfig.Drive.STARTING)
			_check(errors, "паспорт: краны по бокам", cfg.emitters[1].position.x < 0.0 and cfg.emitters[2].position.x > 0.0)


func _check(errors: Array[String], name: String, ok: bool) -> void:
	if not ok:
		errors.append(name)


func _near(errors: Array[String], name: String, got: float, want: float, tol := 0.0001) -> void:
	if absf(got - want) > tol:
		errors.append("%s: получили %s, ждали %s" % [name, got, want])
