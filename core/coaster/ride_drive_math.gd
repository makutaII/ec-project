@tool
class_name RideDriveMath extends RefCounted

###########################
## Математика привода трака горок (ATTN_27 §27.6, шаг C7.1)
###########################
## Чистые функции без сцены: годятся для теста в редакторе (tests/ride_drive_test.gd).
## Единицы: скорость ю/с, ускорение ю/с². Привод задаётся ускорением, а не силой: сила = ускорение × масса вагона,
## поэтому подъёмник тянет вагон любой массы и сцепку из пяти вагонов одинаково (каждый вагон тянется сам).
## Две величины знака:
##  - direction: куда тянет привод вдоль кривой трака, +1 к концу кривой, −1 к началу;
##  - dir_of тележки: знак движения при current_speed > 0 (C_Bogie.dir_of), тоже +1 к концу кривой.
## u: скорость вагона ВДОЛЬ привода (u > 0 едет туда, куда тянет привод). Связь: u = current_speed · direction · dir_of.


## Ускорение привода вдоль его направления при скорости вагона u вдоль привода.
## Тянет к целевой скорости: a = clamp(gain · (target − u), 0, a_max). Быстрее цели: 0 (цепь и колёса не тормозят).
## Встречный вагон (u < 0) получает до a_max: разведённый назад бустер тормозит и выталкивает вагон
static func accel(u: float, target: float, gain: float, a_max: float) -> float:
	return clampf(gain * (target - u), 0.0, maxf(a_max, 0.0))


## Знак перевода «вдоль привода» ↔ «знак current_speed»: current_speed · sgn = u
static func sign_to_chassis(direction: float, bogie_dir: float) -> float:
	var d := 1.0 if direction >= 0.0 else -1.0
	var b := 1.0 if bogie_dir >= 0.0 else -1.0
	return d * b


## Собачка против отката: скорость вдоль привода не уходит ниже нуля. sgn это sign_to_chassis (0 = собачки нет).
## Возвращает новую current_speed
static func pawl(speed: float, sgn: float) -> float:
	if sgn == 0.0:
		return speed
	return 0.0 if speed * sgn < 0.0 else speed


## Угловая скорость колеса бустера, рад/с, вокруг «верха» трака (по правой тройке вокруг up). side: +1 колесо справа
## от оси трака, −1 слева. Колёса стоят по бокам оси, обод прижат внутрь: чтобы обод вёз вагон в сторону direction
## (вдоль кривой), правое и левое колёса крутятся в разные стороны. Скорость обода равна target
static func wheel_omega(target: float, direction: float, radius: float, side: float) -> float:
	if radius <= 0.0:
		return 0.0
	var d := 1.0 if direction >= 0.0 else -1.0
	var sd := 1.0 if side >= 0.0 else -1.0
	return -sd * d * target / radius


## Сколько поперечных сечений у ленты цепи вдоль кривой длины length с шагом step (не меньше двух)
static func ribbon_steps(length: float, step: float) -> int:
	return maxi(2, ceili(length / maxf(step, 0.01)) + 1)
