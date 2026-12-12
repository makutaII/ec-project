class_name CouplerArm extends RefCounted

## Математика рычага процедурной сцепки (ATTN_24 §24.15). Без сцены: работает в системе корня модели, ось Y вверх.
## Рычаг крепится одной точкой (шарнир, pivot) и смотрит наружу вдоль rest_dir (горизонтальный единичный вектор: нос (0,0,-1), хвост (0,0,1)).
## Поза рычага это Vector3(yaw, pitch, slide): поворот вокруг вертикали, наклон, ход по оси рычага (+ наружу).
## Центр головки: pivot + dir(yaw, pitch) * (length + slide).

const EPS := 0.0001
## Ближе шарнира этого расстояния цель не берём: рычаг в покое
const MIN_DIST := 0.05


## Направление оси рычага при повороте yaw и наклоне pitch (положительный pitch поднимает головку)
static func dir_of(rest_dir: Vector3, yaw: float, pitch: float) -> Vector3:
	var d := rest_dir.rotated(Vector3.UP, yaw)
	var right := d.cross(Vector3.UP)
	if right.length_squared() < EPS:
		return d
	return d.rotated(right.normalized(), pitch)


## Центр головки в позе pose
static func head_at(pivot: Vector3, rest_dir: Vector3, length: float, pose: Vector3) -> Vector3:
	return pivot + dir_of(rest_dir, pose.x, pose.y) * (length + pose.z)


## Ориентация узла рычага: -Z узла смотрит наружу вдоль оси рычага
static func basis_of(rest_dir: Vector3, pose: Vector3) -> Basis:
	return Basis.looking_at(dir_of(rest_dir, pose.x, pose.y), Vector3.UP)


## Поза, при которой головка ближе всего к target с учётом люфтов (углы в радианах, ход в единицах).
## Цель дальше или сбоку предела: рычаг встаёт в предельную позу и не дотягивается (так и задуманы допуски)
static func solve(pivot: Vector3, rest_dir: Vector3, length: float, target: Vector3, swing: float, pitch_max: float,
		slide_in: float, slide_out: float) -> Vector3:
	var v := target - pivot
	var dist := v.length()
	if dist < MIN_DIST:
		return Vector3.ZERO
	var d := v / dist
	var rest_h := Vector3(rest_dir.x, 0.0, rest_dir.z).normalized()
	var dh := Vector3(d.x, 0.0, d.z)
	var yaw := 0.0
	if dh.length_squared() > EPS:
		yaw = clampf(rest_h.signed_angle_to(dh.normalized(), Vector3.UP), -swing, swing)
	var pitch := clampf(asin(clampf(d.y, -1.0, 1.0)), -pitch_max, pitch_max)
	var dir := dir_of(rest_dir, yaw, pitch)
	var slide := clampf(v.dot(dir) - length, -slide_in, slide_out)
	return Vector3(yaw, pitch, slide)
