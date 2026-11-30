class_name C_RoadLoopPath extends C_RoadPath

###########################
## Путь разворотной петли (ATTN_28, CS4d)
###########################
## Кривая из пяти точек Безье: прямая lead_in, две четвертьдуги по 90° радиуса radius, прямая lead_in. Ручки у прямых нулевые, у четвертей
## (4/3) * tan(90° / 4) * radius. Радиус для скорости машины считается только на дуге (на прямых INF).
## Параметры из RoadLoopConfig паспорта; radius и deg C_Path берёт из паспорта как у других кусков (deg знак стороны).

const ARC_K := 0.5522847498

var _lead := 26.0


func _lead_in() -> float:
	var idc := get_comp(C_Identity) as C_Identity
	var cfg := idc.object_config as RoadLoopConfig if idc else null
	return cfg.lead_in if cfg != null else _lead


func generate_track_curve(_radius: float, _deg: float) -> Curve3D:
	var r := maxf(_radius, 1.0)
	var sd := 1.0 if _deg >= 0.0 else -1.0
	var lead := _lead_in()
	_lead = lead
	var k := ARC_K * r
	var c := Curve3D.new()
	c.add_point(Vector3.ZERO, Vector3.ZERO, Vector3.ZERO)
	c.add_point(Vector3(0.0, 0.0, -lead), Vector3.ZERO, Vector3(0.0, 0.0, -k))
	c.add_point(Vector3(sd * r, 0.0, -lead - r), Vector3(-sd * k, 0.0, 0.0), Vector3(sd * k, 0.0, 0.0))
	c.add_point(Vector3(sd * 2.0 * r, 0.0, -lead), Vector3(0.0, 0.0, -k), Vector3.ZERO)
	c.add_point(Vector3(sd * 2.0 * r, 0.0, 0.0), Vector3.ZERO, Vector3.ZERO)
	return c


## Радиус только на полуокружности, на прямых бесконечность
func radius_at(s: float) -> float:
	return radius if s >= _lead and s <= _lead + PI * radius else INF
