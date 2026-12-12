extends Node

## Проверка математики рычага процедурной сцепки (CouplerArm, ATTN_24 §24.15) и допусков CouplerVisualConfig.
## Запуск: открыть tests/coupler_arm_test.tscn и нажать F6. Итог в Output: строки PASS/FAIL и «CouplerArm: n/m».

const L := 1.3
const OFF := 8.07
const FRONT_DIR := Vector3(0, 0, -1)
const REAR_DIR := Vector3(0, 0, 1)

var _ok := 0
var _all := 0


func _ready() -> void:
	_test_rest_and_reach()
	_test_limits()
	_test_pair_meeting()
	_test_config()
	print("CouplerArm: %d/%d" % [_ok, _all])
	get_tree().quit(0 if _ok == _all else 1)


func _pose(pivot: Vector3, dir: Vector3, target: Vector3, c: CouplerVisualConfig) -> Vector3:
	return CouplerArm.solve(pivot, dir, L, target, deg_to_rad(c.swing_max_deg), deg_to_rad(c.pitch_max_deg), c.slide_in, c.slide_out)


func _test_rest_and_reach() -> void:
	var c := CouplerVisualConfig.new()
	var pivot := Vector3(0, 0, OFF - L)
	var rest := Vector3(0, 0, OFF)
	var p0 := _pose(pivot, REAR_DIR, rest, c)
	_check("цель в точке покоя: поза нулевая", p0.length() < 1e-4)
	_check("head_at в нулевой позе даёт точку покоя", CouplerArm.head_at(pivot, REAR_DIR, L, Vector3.ZERO).is_equal_approx(rest))
	var target := Vector3(0.3, 0.0, OFF + 0.1)
	var p := _pose(pivot, REAR_DIR, target, c)
	_check("боковая цель в допуске: головка доходит", CouplerArm.head_at(pivot, REAR_DIR, L, p).distance_to(target) < 1e-3)
	var tn := Vector3(0.3, 0.0, -(OFF + 0.1))
	var pn := _pose(Vector3(0, 0, -(OFF - L)), FRONT_DIR, tn, c)
	_check("то же на носовом торце", CouplerArm.head_at(Vector3(0, 0, -(OFF - L)), FRONT_DIR, L, pn).distance_to(tn) < 1e-3)
	var b := CouplerArm.basis_of(REAR_DIR, p)
	_check("ось -Z узла рычага смотрит на головку", (-b.z).is_equal_approx((target - pivot).normalized()))


func _test_limits() -> void:
	var c := CouplerVisualConfig.new()
	var pivot := Vector3(0, 0, OFF - L)
	var far_side := Vector3(3.0, 0.0, OFF)
	var p := _pose(pivot, REAR_DIR, far_side, c)
	_check("поворот ограничен swing_max_deg", absf(absf(p.x) - deg_to_rad(c.swing_max_deg)) < 1e-4)
	_check("цель за пределом поворота: головка не доходит (люфт)", CouplerArm.head_at(pivot, REAR_DIR, L, p).distance_to(far_side) > 0.5)
	var far_out := Vector3(0, 0, OFF + 2.0)
	var po := _pose(pivot, REAR_DIR, far_out, c)
	_check("ход наружу ограничен slide_out", is_equal_approx(po.z, c.slide_out))
	var far_in := Vector3(0, 0, OFF - 2.0)
	var pi := _pose(pivot, REAR_DIR, far_in, c)
	_check("ход внутрь ограничен slide_in", is_equal_approx(pi.z, -c.slide_in))
	var up := Vector3(0, 3.0, OFF)
	var pu := _pose(pivot, REAR_DIR, up, c)
	_check("наклон ограничен pitch_max_deg", absf(pu.y - deg_to_rad(c.pitch_max_deg)) < 1e-4)
	_check("цель в шарнире: покой", _pose(pivot, REAR_DIR, pivot, c).length() < 1e-6)


## Два вагона на повороте: торцы в покое разошлись боком и вдоль, оси повёрнуты на 20 градусов. Рычаги ведут головки в общую точку
func _test_pair_meeting() -> void:
	var c := CouplerVisualConfig.new()
	var ta := Transform3D.IDENTITY
	var head_a := ta * Vector3(0, 0, OFF)
	var tb_basis := Basis(Vector3.UP, deg_to_rad(20.0))
	var want_b := head_a + Vector3(0.25, 0.0, 0.10)
	var tb := Transform3D(tb_basis, want_b - tb_basis * Vector3(0, 0, -OFF))
	var head_b := tb * Vector3(0, 0, -OFF)
	var meet := (head_a + head_b) * 0.5
	var pa := _pose(Vector3(0, 0, OFF - L), REAR_DIR, ta.affine_inverse() * meet, c)
	var pb := _pose(Vector3(0, 0, -(OFF - L)), FRONT_DIR, tb.affine_inverse() * meet, c)
	var ha := ta * CouplerArm.head_at(Vector3(0, 0, OFF - L), REAR_DIR, L, pa)
	var hb := tb * CouplerArm.head_at(Vector3(0, 0, -(OFF - L)), FRONT_DIR, L, pb)
	_check("пара на повороте: головки совпали (%.4f)" % ha.distance_to(hb), ha.distance_to(hb) < 0.01)
	_check("повороты рычагов малы (не больше допуска)", absf(pa.x) < deg_to_rad(c.swing_max_deg) and absf(pb.x) < deg_to_rad(c.swing_max_deg))
	# Те же вагоны с жёсткой сцепкой (без рычага): головки в покое разошлись
	_check("без рычагов головки расходились бы (%.3f)" % head_a.distance_to(head_b), head_a.distance_to(head_b) > 0.2)


func _test_config() -> void:
	var c := CouplerVisualConfig.new()
	_check("tail не меньше slide_in (конец рычага не покажется)", c.tail >= c.slide_in)
	_check("шарнир глубже стенки торца: arm_length больше расстояния от точки сцепки до торца кузова", c.arm_length > 0.56)
	var c2 := CouplerVisualConfig.new()
	_check("одинаковые конфиги дают один ключ общих мешей", c.shape_key() == c2.shape_key())
	c2.arm_length = 1.5
	_check("другая форма даёт другой ключ", c.shape_key() != c2.shape_key())


func _check(name: String, ok: bool) -> void:
	_all += 1
	if ok:
		_ok += 1
		print("PASS ", name)
	else:
		print("FAIL ", name)
