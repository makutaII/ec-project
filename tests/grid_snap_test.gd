extends Node

## Проверка привязки к сетке (ATTN_17 §17.4): математика решётки GridSnap, список шагов и поведение BuildOptions
## (приведение шага к списку, grid_xz при выключенной и включенной сетке). Запуск: открыть tests/grid_snap_test.tscn и нажать F6.
## Итог в Output: строки PASS/FAIL и «GridSnap: n/m».

const EPS := 0.0001

var _ok := 0
var _all := 0


func _ready() -> void:
	_test_math()
	_test_steps()
	_test_options()
	print("GridSnap: %d/%d" % [_ok, _all])
	get_tree().quit(0 if _ok == _all else 1)


func _test_math() -> void:
	_check("snap_value: 1.37 на шаге 0.5 даёт 1.5", is_equal_approx(GridSnap.snap_value(1.37, 0.5), 1.5))
	_check("snap_value: -1.37 на шаге 0.5 даёт -1.5", is_equal_approx(GridSnap.snap_value(-1.37, 0.5), -1.5))
	_check("snap_value: 10.2 на шаге 4.6 даёт 9.2", absf(GridSnap.snap_value(10.2, 4.6) - 9.2) < EPS)
	_check("snap_value: шаг 0 оставляет число", GridSnap.snap_value(1.37, 0.0) == 1.37)
	var p := GridSnap.snap_xz(Vector3(2.4, 7.7, -2.6), 1.0)
	_check("snap_xz: X и Z на решётке, Y прежний", is_equal_approx(p.x, 2.0) and is_equal_approx(p.z, -3.0) and p.y == 7.7)
	_check("on_grid: узел решётки", GridSnap.on_grid(Vector3(4.6, 0.0, 9.2), 4.6))
	_check("on_grid: трак, поставленный без сетки, вне решётки", not GridSnap.on_grid(Vector3(4.7, 0.0, 9.2), 4.6))
	# Повторная привязка ничего не меняет (трак на решётке не «ползёт»)
	var q := GridSnap.snap_xz(Vector3(3.3, 0.0, 8.1), 0.5)
	_check("snap_xz идемпотентна", GridSnap.snap_xz(q, 0.5).is_equal_approx(q))
	# Погрешность не больше половины шага по каждой оси
	var worst := 0.0
	for i in 200:
		var v := float(i) * 0.137 - 13.0
		worst = maxf(worst, absf(GridSnap.snap_value(v, 5.0) - v))
	_check("отклонение от узла не больше половины шага", worst <= 2.5 + EPS)


func _test_steps() -> void:
	var sorted := true
	for i in range(1, GridSnap.STEPS.size()):
		if GridSnap.STEPS[i] <= GridSnap.STEPS[i - 1]:
			sorted = false
	_check("шаги по возрастанию, без повторов", sorted)
	for s in [0.1, 0.2, 0.5, 1.0, 2.0, 5.0]:
		_check("обычный шаг %.1f есть в списке" % s, GridSnap.STEPS.has(s))
	for s in GridSnap.SPECIAL:
		_check("особый шаг %.1f есть в списке" % s, GridSnap.STEPS.has(s))
	_check("шаг по умолчанию есть в списке", GridSnap.STEPS.has(GridSnap.DEFAULT_STEP))
	_check("index_of: 4.6 даёт индекс своего шага", is_equal_approx(GridSnap.STEPS[GridSnap.index_of(4.6)], 4.6))
	_check("nearest_step: 0.9 даёт 1.0", is_equal_approx(GridSnap.nearest_step(0.9), 1.0))
	_check("nearest_step: 100 даёт максимум", is_equal_approx(GridSnap.nearest_step(100.0), GridSnap.STEPS[-1]))
	_check("label: у междупутья пояснение, у обычного число", GridSnap.label(4.6).contains("NEM 112") and GridSnap.label(0.5) == "0.5")


func _test_options() -> void:
	var o := BuildOptions.new()
	_check("по умолчанию сетка выключена, шаг 1.0", not o.grid_snap and is_equal_approx(o.grid_step, 1.0))
	var p := Vector3(2.4, 3.0, -2.6)
	_check("grid_xz при выключенной сетке отдаёт точку как есть", o.grid_xz(p) == p)
	o.grid_snap = true
	_check("grid_xz при включенной сетке: узел 1.0", o.grid_xz(p).is_equal_approx(Vector3(2.0, 3.0, -3.0)))
	o.grid_step = 5.2
	_check("шаг 5.2 принят", is_equal_approx(o.grid_step, 5.2))
	o.grid_step = 3.0
	_check("чужой шаг 3.0 приводится к ближайшему из списка", GridSnap.STEPS.has(o.grid_step))
	var n := 0
	o.option_changed.connect(func(_k: StringName) -> void: n += 1)
	o.grid_step = o.grid_step
	_check("тот же шаг сигнала не шлёт", n == 0)


func _check(name: String, ok: bool) -> void:
	_all += 1
	if ok:
		_ok += 1
		print("PASS ", name)
	else:
		print("FAIL ", name)
