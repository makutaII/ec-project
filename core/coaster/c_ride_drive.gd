class_name C_RideDrive extends Component

###########################
## Привод трака горок: цепной подъёмник и колёсный бустер (ATTN_27 §27.6, шаг C7.1)
###########################
## Висит на траке. Сам ничего не считает каждый кадр: параметры читает C_Chassis вагона через C_RideDrive.sample().
## Режимы:
##  chain: Chain Lift Hill. Тянет вагон к скорости цепи target_speed ускорением не больше accel_max; вагон быстрее цепи
##         не тормозит (ускорение 0); собачка не даёт откатиться назад (скорость вдоль привода не ниже 0);
##  boost: Tire Booster. Колёса разгоняют вагон до target_speed; собачки нет, встречный вагон тормозится и выталкивается
##         (бустер, развёрнутый на 180°, это тормоз).
## Привод действует на всё, что стоит на этом траке (вся кривая). Направление direction относительно кривой трака:
## +1 к концу кривой, −1 к началу. Разворот трака на 180° (Q/E) разворачивает и привод.
## Параметры приходят из RideDriveSetting (.tres объекта), в сейв не пишутся.
## Кэш: тележка запоминает привод своего трака (BogieData.drive_track, BogieData.drive), get_comp идёт один раз на смену трака.

const MODE_CHAIN := &"chain"
const MODE_BOOST := &"boost"

var mode: StringName = MODE_CHAIN
var direction := 1.0
## Целевая скорость цепи или колёс, ю/с
var target_speed := 3.5
## Предел ускорения, ю/с². Должен быть больше, чем тянет уклон: G · grade_k · sin(θ) (при grade_k 2 и 15° около 5, при 35° около 11)
var accel_max := 12.0
## Жёсткость разгона, 1/с: ускорение = gain · (target − u). Под нагрузкой скорость чуть ниже цели на (уклон + трение) / gain.
## Цепь жёсткая (20), колёса бустера мягче (6)
var gain := 20.0


func has_pawl() -> bool:
	return mode == MODE_CHAIN


## Привод под тележками вагона. Возвращает Vector3:
##  x: ускорение вагона в знаке current_speed (ю/с², на единицу массы), сумма по тележкам на приводах, делённая на число тележек;
##  y: знак собачки (RideDriveMath.sign_to_chassis) или 0, если собачки нет;
##  z: 1, если хоть одна тележка стоит на приводе, иначе 0.
static func sample(bogie_comp: C_Bogie, speed: float) -> Vector3:
	var out := Vector3.ZERO
	if bogie_comp == null:
		return out
	var n := bogie_comp.bogies_data.size()
	if n == 0:
		return out
	for b in bogie_comp.bogies_data:
		var track: Entity = b.current_track
		if not is_instance_valid(track):
			continue
		if b.drive_track != track:   # смена трака: один поиск компонента, дальше кэш
			b.drive_track = track
			b.drive = track.get_comp(C_RideDrive)
		var d := b.drive as C_RideDrive
		if d == null:
			continue
		var sgn := RideDriveMath.sign_to_chassis(d.direction, bogie_comp.dir_of(b))
		out.x += RideDriveMath.accel(speed * sgn, d.target_speed, d.gain, d.accel_max) * sgn / float(n)
		if d.has_pawl():
			out.y = sgn
		out.z = 1.0
	return out
