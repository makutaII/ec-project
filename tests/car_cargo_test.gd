extends Node3D

## Тест груза (ATTN_28 §28.4). Запуск: tests/car_cargo_test.tscn, F6, смотреть Output. FAIL быть не должно.
## Сценарий: два ящика в кузове штабелем, машина переехала, выбор мышью, опрокидывание.

const TRUCK := "res://data/cars/objects/truck_flatbed.tres"
const CRATE := "res://data/cargo/objects/cargo_crate.tres"

var _fails := 0


func check(title: String, ok: bool) -> void:
	if not ok:
		_fails += 1
	print(("  OK    " if ok else "  FAIL  "), title)


func _spawn(path: String, pos: Vector3) -> Entity:
	var e: Entity = EntityFactory.new().create_from_setting(load(path))
	e.position = pos
	add_child(e)
	return e


func _frames(n: int) -> void:
	for i in n:
		await get_tree().physics_frame


func _ready() -> void:
	var truck := _spawn(TRUCK, Vector3.ZERO)
	var a := _spawn(CRATE, Vector3(20, 0.5, 0))
	var b := _spawn(CRATE, Vector3(24, 0.5, 0))
	await _frames(5)
	var vis := truck.get_comp(C_CarVisual) as C_CarVisual
	var ca := a.get_comp(C_Cargo) as C_Cargo
	var cb := b.get_comp(C_Cargo) as C_Cargo
	check("у грузовика есть кузов", vis.bed.size.z > 5.0 and absf(vis.bed.end.y - 1.4) < 0.01)
	check("габарит ящика по мешу", ca.size().is_equal_approx(Vector3(1.2, 1.0, 1.2)))
	check("брошенный мимо это свободное тело", ca.state == C_Cargo.State.FREE)
	var from := Vector3(0.0, 20.0, 1.0)
	var bed := C_Cargo.find_bed(get_tree(), from, Vector3.DOWN, ca.size(), 0.0, ca)
	check("луч над кузовом находит кузов", not bed.is_empty() and bed.car == truck)
	ca.load_to(bed.car, bed.local)
	var bed2 := C_Cargo.find_bed(get_tree(), from, Vector3.DOWN, cb.size(), 0.0, cb)
	check("второй ящик ложится сверху", not bed2.is_empty() and absf((bed2.local as Transform3D).origin.y - 2.4) < 0.01)
	cb.load_to(bed2.car, bed2.local)
	check("слишком большой не помещается", C_Cargo.find_bed(get_tree(), from, Vector3.DOWN, Vector3(4, 1, 1), 0.0).is_empty())
	var edge := C_Cargo.find_bed(get_tree(), Vector3(1.25, 20.0, 1.0), Vector3.DOWN, ca.size(), 0.0, ca)
	check("у борта ящик не вылезает", not edge.is_empty() and (edge.local as Transform3D).origin.x <= 0.71)
	truck.global_position = Vector3(5, 0, -3)
	await _frames(3)
	check("груз едет с машиной", a.global_position.distance_to(truck.global_transform * ca.local.origin) < 0.01)
	var area_hit := {"collider": vis.pick_area, "position": Vector3.ZERO, "normal": Vector3.UP}
	var ray := {"from": b.global_position + Vector3.UP * 10.0, "dir": Vector3.DOWN}
	check("клик по грузу в кузове выбирает груз", C_Cargo.prefer_loaded(get_tree(), area_hit, ray).collider == cb.rb)
	var data := ca.save_data()
	check("сейв помнит кузов", data.loaded and (data.car_at as Vector3).is_equal_approx(truck.global_position))
	truck.global_basis = Basis(Vector3.FORWARD, PI * 0.5)
	await _frames(3)
	check("опрокинулась: груз вывалился", ca.state == C_Cargo.State.FREE and cb.state == C_Cargo.State.FREE)

	print("== Итого: %s" % ("всё прошло" if _fails == 0 else "провалено проверок: %d" % _fails))
