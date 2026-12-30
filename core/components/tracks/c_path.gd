class_name C_Path extends ICapability

####################
## Способность, Библиотека действий. Она живет на объекте всегда.
####################
## Описывает физическое свойство объекта («у меня есть Path3d» «у меня есть Ballast»),
## содержит внутри себя логику расчета 
##
## Path3d генерится в ентити
## 
## Коллизия Балласт в слое 4 по умолчанию
## Коллизии Балласта генерятся, если в сцене есть нода балласт и у нее нет коллизий,
## иначе используется коллизия сцены или игнорируется создание балласта вовсе - нет в 
## сцене - нет в объекте.

# Радиус и угол заполняются в редакторе в pat_setting при создании ентити 
var radius: float 
var deg: float 

var path_node: Path3D
var curve: Curve3D

var ballast_node: Area3D
var head_node : StaticBody3D #  Статик нода рельсов

var pivot_offset := Vector3.ZERO 

# Параметры из паспорта (TrackConfig). Задает PathSetting.apply_passport при создании, компонент паспорт не читает
## false: у сущности нет паспорта TrackConfig, путь не строится
var has_passport := false
## Высота поверхности катания из паспорта. < 0: не задана, берем номинал из Global.settings
var track_height := -1.0
## Трак тоннельный по паспорту (.tres)
var allow_underground := false
## Ширина коллизии основания из паспорта (TrackConfig.collision_width), 0 = глобальная из настроек. Для траков со сценой
## Blender, у которых коллизию балласта генерирует C_Path (у процедурных ее строит визуал по TrackStyle)
var collision_width := 0.0

# XX claude-terra --- пандус и подготовка к Flex ---
var rise := 0.0       # подъем вдоль трака (ю), только прямые

# XX claude-terra 13.14 H5c
## Режим ложа трака на поле высот: AUTO (выемка или насыпь с откосом field_bed_run), STRIP (режется и насыпается только ширина
## балласта с плечом, борта почти вертикальные, остальной холм цел), OFF (без ложа). Трак с флагом U ложа не получает при любом режиме
enum BedMode { AUTO, STRIP, OFF }
const BED_STEEP_MIN := 0.02
const BED_STEEP_MAX := 1.5
var bed_mode: int = BedMode.AUTO
## Откос бортов в режиме STRIP, ю в плане на 1 ю высоты. 0 = по умолчанию из GlobalSetting.field_bed_strip_run
var bed_steep := 0.0
var pitch := 0.0      # угол наклона инстанса, рад
## true: origin сущности в середине кривой (жесткие траки). false: в начале (flex)
var centered := true

var _radii := PackedFloat32Array()   # радиус на каждом шаге baked-кривой (только flex)
var _radii_step := 1.0

## Замена из багнутой
## Высота поверхности катания над origin пути, ю. Все, кто ездит по траку или садится на него, читают только это.
var _head_h := -1.0   # < 0: не задана, берём из конфига при первом обращении


## «Верх» поверхности трака в мире в точке offset маршрута route. Vector3.UP, пока крена нет (как всегда было), иначе вектор,
## повёрнутый креном вокруг оси трака. На него опираются тележка, кузов и посадка вагона (ATTN_27, шаг C5.3).
## Не зависит от направления движения: у соседей на стыке совпадает один и тот же мировой вектор
func surface_up_at(offset: float, route: int = 0) -> Vector3:
	var crv := curve_of(route)
	if crv == null or path_node == null:
		return Vector3.UP
	var total := crv.get_baked_length()
	var up := TrackMeshBuilder.surface_up_local(crv, clampf(offset, 0.0, total), total)
	if up == Vector3.UP:
		return up   # без крена: точно UP, без поворота в мировые координаты
	return (path_node.global_basis * up).normalized()


## Высота поверхности катания над origin пути, ю. Все, кто ездит по траку или садится на него, читают только это.
func head_height() -> float:
	if _head_h < 0.0:
		_head_h = track_height if track_height >= 0.0 else Global.settings.get_track_height()
	return _head_h


## Для стиля (шаг 2): TrackStyle переопределяет высоту
func set_head_height(h: float) -> void:
	_head_h = h
	
## =======================

func on_added():
	pass



func on_entity_ready() -> void:
	# XX claude-perf: тени траков по настройке (по умолчанию выключены), потом при ее смене
	call_deferred("_sync_track_shadows")
	if is_instance_valid(GFX) and not GFX.track_shadows_changed.is_connected(_on_track_shadows_changed):
		GFX.track_shadows_changed.connect(_on_track_shadows_changed)
	if not has_passport:
		return

	# radius, deg, rise уже заданы адаптером (PathSetting.apply_passport)
	# Защита от нулевой длины: radius у прямой это её длина (flex стартует прямой 10)
	if absf(deg) < 0.01 and radius < 0.49:
		radius =0.5
	# Пандус на дуге - rise проигнорирован
	if absf(deg) > 0.01 and rise != 0.0:
		rise = 0.0
	pitch = asin(clampf(rise / maxf(radius, 0.01), -1.0, 1.0)) if rise != 0.0 else 0.0
	var pivot = get_comp(C_Pivot)
	if pivot: pivot_offset = pivot.offset
	
	# Генерируем математически точную кривую
	curve = generate_track_curve(radius, deg)
	
	# Синхронизируем её с визуальной нодой Path3D, если она есть в сцене
	path_node = _generate_path()
	
	# Синхронизируем коллизии балласта с нодой Ballast, если она есть в сцене
	_sync_with_visual_ballast()
	
	# Синхронизируем коллизии рельсов с нодами сцены
	# Здесь или в отдельной функции делаем статик
	_sync_with_visual_heads()
## Замена из багнутой
	if absf(head_height() - Global.settings.get_track_height()) > 0.001:
		#push_warning("%s: head_height %.2f != номинал %.2f" % [entity.name, head_height(), Global.settings.get_track_height()])
		pass
	# XX claude-terra T6: трак тоннельный по конфигу (.tres)
	if allow_underground and not has_comp(C_Tunnel):
		entity.add_component(C_Tunnel.new())
	



# Генерируем ноду Path3D и новый оффсет в C_Pivot 
func _generate_path() -> Path3D:

	var _path_n = Path3D.new()
	entity.add_child(_path_n)
	_path_n.name = 'Path3d_generated'
	
	_path_n.curve = curve
	var curve_length = _path_n.curve.get_baked_length()

	# Середина кривой
	var _new_offset = Vector3.ZERO   # XX claude-terra
	if centered:
		_new_offset = center_offset(_path_n.curve)
	
	# И пересчет offset по новой кривой
	_path_n.position = _new_offset
	entity.send_event('on_offset_changed', {"new_offset": _new_offset}) # В C_Pivot
	pivot_offset = _new_offset
	entity.send_event('on_slope_changed', {"pitch": pitch})   # XX claude-terra в C_TrackVisual

	return _path_n



## Сдвиг Path3D, при котором origin сущности оказывается в середине кривой. Переезд держит origin на уровне концов
func center_offset(c: Curve3D) -> Vector3:
	return - c.sample_baked_with_rotation(c.get_baked_length() / 2.0).origin


## Свои разрезы кривой на коробки коллизии основания (расстояния вдоль кривой). Пусто: обычные
func collision_cuts_override(_inset: float) -> PackedFloat32Array:
	return PackedFloat32Array()


## Синхронизируем ноду "Ballast" с нодой сцены внутри C_TrackVisual
## Размер сегмента коллизии балласта: глобальный из настроек, но ширина из паспорта, если она задана
func _ballast_size() -> Vector2:
	var sz: Vector2 = Global.settings.track_ballast_segment.size
	if collision_width > 0.0:
		sz.x = collision_width
	return sz


func _sync_with_visual_ballast():
	var visual = get_comp(C_TrackVisual)

	if not visual or not visual.instance: return

	# Находим ноду балласта 
	ballast_node = _find_ballast_recursive(visual.instance)
	# Проверка сцены. Eсли в ней балласта нет, то значит он не нужен, выходим
	if not ballast_node: return 

	#Если коллизия есть, то она сделана в сцене специально для оптимизации (прямая состоит из одного сегмента например) или намеренно - оставляем.
	# Расчет балласта. Если у балласта нет коллизий, то будем генерить.
	var _debug_color=Color("00b296ff")
	var gs_ballast = Global.settings.track_ballast_segment
	if ballast_node.get_child_count() == 0: 
		# основной балласт
		var dynamic_count = _calculate_collision_count(radius, deg, gs_ballast.deg_per_segment)
		_generate_collision_segments(ballast_node, dynamic_count, _ballast_size(),  gs_ballast.offset_x, 0, gs_ballast.start_end_padding , gs_ballast.gap, gs_ballast.align_ends)

		_debug_color=Color("fd3fadff")
		
	#INFO цвет коллизий для дебага
	
	var collision_shapes =  ballast_node.get_children()
	for seg in collision_shapes:
		seg.set_debug_color(_debug_color)



## Синхронизируем ноды "HeadStaticBody3D" с нодами сцены внутри C_TrackVisual
func _sync_with_visual_heads():
	var visual = get_comp(C_TrackVisual) as C_TrackVisual
	if not visual or not visual.instance: return

	# Находим ноды рельсов
	head_node = visual.static_node

	# 1️⃣ Проверка сцены. Eсли в ней рельсов, то значит он не нужен, выходим
	if not head_node: return 

	#Если коллизия есть, то она сделана в сцене специально для оптимизации (прямая состоит из одного сегмента например) или намеренно - оставляем.

	# 2️⃣ Расчет статик. Если нет коллизий, то будем генерить.
	var gs_head = Global.settings.track_head_segment
	var gs_ballast = Global.settings.track_ballast_segment
	var dynamic_count = _calculate_collision_count(radius, deg, gs_head.deg_per_segment)
	
	
	var _debug_color=Color("008427ff")
	
	# 3️⃣ 0️⃣  Вешаем статик на балласт, если надо
	if not head_node or head_node.get_child_count() == 0: # Метод генерации статикбоди трака
		
		if gs_head.static_generation_ballast:
			_generate_collision_segments(head_node, dynamic_count, _ballast_size(),  gs_ballast.offset_x, 0, gs_ballast.start_end_padding , gs_ballast.gap, gs_ballast.align_ends)

		# 3️⃣ 1️⃣  Вешаем  1 большой  хедстатик 
		if gs_head.static_generation_heads == 1 :  # Метод генерации статик
			_generate_collision_segments(head_node , dynamic_count, gs_head.size,  0 , gs_ballast.size.y, gs_head.start_end_padding , gs_head.gap, gs_ballast.align_ends)
			
			# 3️⃣ 2️⃣  Вешаем 2 статик на хеды
		elif gs_head.static_generation_heads == 2 : # Метод генерации статик
			# Правый хед
			_generate_collision_segments(head_node , dynamic_count, gs_head.size, gs_head.offset_x, gs_ballast.size.y, gs_head.start_end_padding , gs_head.gap, gs_ballast.align_ends)
			# Левый хед
			_generate_collision_segments(head_node , dynamic_count, gs_head.size, -gs_head.offset_x, gs_ballast.size.y, gs_head.start_end_padding , gs_head.gap, gs_ballast.align_ends)

		_debug_color=Color("1722ffff")
		
	#INFO цвет коллизий для дебага
	var collision_shapes =  head_node.get_children()
	for seg in collision_shapes:
		seg.set_debug_color(_debug_color)
	
		


## Процедурный генератор кривой с идеальными касательными на торцах
func generate_track_curve(_radius: float, _deg: float) -> Curve3D:
	var new_curve = Curve3D.new()
	
	if abs(_deg) < 0.01:
		# --- ЧАСТНЫЙ СЛУЧАЙ: ПРЯМОЙ ТРАК ---
		# Первая точка в нуле, вторая уходит по оси -Z на расстояние radius (длину)
		# Ручки строго нулевые, так как это идеальная прямая
		new_curve.add_point(Vector3.ZERO, Vector3.ZERO, Vector3.ZERO)
		# XX claude-terra _radius = длина вдоль уклона, горизонтальная проекция короче
		var h_len := sqrt(maxf(_radius * _radius - rise * rise, 0.0))
		new_curve.add_point(Vector3(0, rise, -h_len), Vector3.ZERO, Vector3.ZERO)
		
	else:
		# --- РАДИУСНЫЙ ТРАК (ДУГА ОКРУЖНОСТИ) ---
		var alpha = deg_to_rad(abs(_deg))
		var dir_sign = sign(_deg)
		if dir_sign == 0: dir_sign = 1.0 # Предохранитель
		
		# Идеальная длина управляющих векторов Безье для дуги окружности
		var L = (4.0 / 3.0) * tan(alpha / 4.0) * _radius
		
		# 1. СТАРТОВАЯ ТОЧКА (всегда в нуле, направлена строго вперед по -Z)
		var start_pos = Vector3.ZERO
		var start_in = Vector3.ZERO
		var start_out = Vector3(0, 0, -L) # Смотрит вперед, обеспечивая идеальный торец
		new_curve.add_point(start_pos, start_in, start_out)
		
		# 2. КОНЕЧНАЯ ТОЧКА (вычисляется через тригонометрию дуги)
		# Если dir_sign = 1 (вправо), координата X положительная. Если -1 (влево) — отрицательная.
		var end_pos = Vector3(
			dir_sign * _radius * (1.0 - cos(alpha)), 
			0, 
			-_radius * sin(alpha)
			)
		
		# Ручка "внутрь" (end_in) должна быть направлена строго назад по касательной к окружности
		var end_in = Vector3(-dir_sign * sin(alpha), 0, cos(alpha)) * L
		var end_out = Vector3.ZERO
		new_curve.add_point(end_pos, end_in, end_out)
		
	return new_curve
	
	

### Расчет оптимального количества сегментов коллизии
func _calculate_collision_count(track_radius: float, track_deg: float, deg_per_segment: float) -> int:
	# 1. Прямые траки (или нулевой радиус)
	if track_radius == 0.0 or track_deg == 0.0:
		return 1 # Одной длинной коробки достаточно
		
	# 2. Настройки аппроксимации кривой
	# Сколько градусов дуги может покрывать один прямой сегмент коллизии
	
	# 15.0 - отличный баланс: на 90 градусов будет 6 боксов, на 45 градусов — 3 бокса.
	# 3. Считаем количество (округляем вверх, чтобы покрыть весь угол)
	var count = ceil(abs(track_deg) / deg_per_segment)
	
	# Любая кривая должна состоять минимум из 2 сегментов для формирования угла
	return int(max(2, count))
		
	
## ====Вроде рабочая====
## Универсальная генерация сегментов коллизий
func _generate_collision_segments(
	target_node: Node3D, # родительская нода
	count: int, # количество сегментов
	cross_size: Vector2, # размеры без Z
	x_offset: float = 0.0, # смещение влево
	y_offset: float = 0.0, # смещение вверх
	start_end_padding: float = 0.0, # смещение первого последнего сегмента
	gap: float = 0.0, # зазор
	align_ends: bool = true # Выравнивание торцов
) -> void:

	# 1. Вычисление размеров сегмента

	var l_arc = (radius - x_offset) * deg_to_rad(deg) if deg != 0.0 else (radius - x_offset)
	var _segment_size_z = 0.0
	if count == 1:
		_segment_size_z =  radius+start_end_padding * 2.0
	else:
		_segment_size_z = (l_arc - gap * (count - 1) + start_end_padding * 2.0) / count

	var _segment_size = Vector3(cross_size.x, cross_size.y, _segment_size_z)

	
		
	# 2. Оптимизация памяти: один общий ресурс формы на все сегменты
	var shared_shape = BoxShape3D.new()
	shared_shape.size = _segment_size
	
	# 3. Предрасчет неизменяемых значений
	var padding_angle = rad_to_deg(asin(start_end_padding / radius)) if radius != 0.0 else 0.0
	var offset_z_delta = _segment_size_z * 0.5 - start_end_padding
	var _z = radius / 2  if count == 1 else 0.0 # если прямая то сразу в центр
	var return_offset = Vector3(-radius, -cross_size.y * 0.5, _z)
	var base_x = -radius + x_offset   # если прямая то сразу в центр


	# 💡 Генерация сегментов
	for i in range(count):
		var _d: float
		var s_z: float = 0.0
		var _last_segment: int = -1

		# Расчет угла и торцевых смещений
		if i == 0: # Первая коллизия
			if align_ends:
				_d = 0.0
				s_z = -offset_z_delta
			else:
				_d = deg * 0.5 / float(count) - padding_angle

		elif i == count - 1: # Последняя коллизия
			_last_segment = 1
			if align_ends:
				_d = deg
				s_z = offset_z_delta
			else:
				_d = deg * (i + 0.5) / float(count) + padding_angle

		else: # Промежуточные сегменты
			_d = deg * (i + 0.5) / float(count)

		# Инстанцирование и трансформация
		var new_segment = CollisionShape3D.new()
		new_segment.shape = shared_shape
		target_node.add_child(new_segment)

		var _segment_tr = Transform3D(Basis.IDENTITY, Vector3(base_x, y_offset, s_z ))
		_d = 0.0  if count == 1 else _d # если прямая то 0
		_segment_tr = _segment_tr.rotated(Vector3.UP, deg_to_rad(-_d))
		_segment_tr.origin -= return_offset
		
		new_segment.transform = _segment_tr


#------SAVE\LOAD----

## Данные для сохранения.
## Этот компонент отвечает за path и ballast. На данном этапе из этих значений можно получить копию трака
func save_data() -> Dictionary:
	var d := {
		'comp_path':get_script().resource_path,		# "res://core/components/c_power_clip.gd"
		'comp_name':get_script().resource_path.get_file().get_basename(),
		"radius": radius,
		"rise": rise,   # XX claude-terra
		"deg": deg
	}
	if bed_mode != BedMode.AUTO:   # XX claude-terra 13.14 H5c: только отличное от умолчания
		d["bed_mode"] = bed_mode
	if bed_steep > 0.0:
		d["bed_steep"] = bed_steep
	return d


func load_data(data: Dictionary) -> void:
	bed_mode = clampi(int(data.get("bed_mode", BedMode.AUTO)), BedMode.AUTO, BedMode.OFF)   # XX claude-terra 13.14 H5c
	bed_steep = clampf(float(data.get("bed_steep", 0.0)), 0.0, BED_STEEP_MAX)
	if data.has("radius"):
		radius = data.radius
	if data.has("deg"):
		deg = data.deg
	if data.has("rise"):   # XX claude-terra
		rise = data.rise


# XX claude-terra ===== Flex-ready API =====
## Радиус кривой в точке s (расстояние вдоль кривой). INF для прямой
func radius_at(s: float) -> float:
	if _radii.is_empty():            # жесткий трак
		return radius if absf(deg) > 0.01 else INF
	return _radii[clampi(roundi(s / _radii_step), 0, _radii.size() - 1)]


## Радиус один на весь кусок (жёсткая прямая или дуга): тогда `radius_at` достаточно спросить один раз
func radius_is_constant() -> bool:
	return _radii.is_empty()


# XX claude-terra
## Единственная точка, через которую flex меняет форму пути
func set_curve(c: Curve3D) -> void:
	curve = c
	if path_node:
		path_node.curve = c
	_bake_radii()
	entity.send_event("on_curve_changed", {})


# XX claude-terra
func _bake_radii() -> void:
	_radii = PackedFloat32Array()
	if not curve:
		return
	var length := curve.get_baked_length()
	if length < 0.01:
		return
	var n := maxi(3, ceili(length) + 1)
	_radii_step = length / float(n - 1)
	var pts := PackedVector2Array()
	for i in n:
		var p := curve.sample_baked(_radii_step * i)
		pts.append(Vector2(p.x, p.z))
	_radii = FlexSolver.radii(pts)


## XX claude-coaster C6.1: путь сам считает боковую нагрузку на вагон (RideDynamics), поэтому общая проверка центробежной силы
## (C_Chassis._check_derailment, сход «hi speed» по радиусу в плане) для него не нужна и отключается
func handles_lateral_load() -> bool:
	return false


## На сколько origin Entity стоит выше земли, когда нижняя точка трака касается её (якорь высоты).
## Origin жёсткого трака в середине кривой: у пандуса нижний конец на уровне, центр выше на |rise|/2.
## XX claude-coaster C6.1: виртуальный, C_RidePath считает по нижней точке кривой и нижнему краю основания при крене.
## Для остальных траков результат прежний (C_TrackDraggable раньше считал это сам)
func ground_anchor() -> float:
	return absf(rise) * 0.5 if centered else 0.0


# XX claude-car CS1 (ATTN_28 §28.3)
## Сеть пути: ключ совместимости сокетов. У рельсов, стрелок и горок &"rail", у дороги (C_RoadPath) &"road".
## Сокеты разных сетей не стыкуются, не считаются соседями и не занимают друг другу стык
func network_id() -> StringName:
	return &"rail"


# XX claude-car CS1
## Сеть сущности по её пути. Сущность без C_Path (и null) считается рельсовой
## XX claude-car CS6 E2: семейство сети для блокировки при пересечении: дороги road и road2 (одно- и двусторонние) мешают друг другу, рельсы и дороги нет
static func network_family(net: StringName) -> StringName:
	return &"road" if net == &"road2" else net


static func network_of(e: Entity) -> StringName:
	var p := e.get_comp(C_Path) as C_Path if e != null else null
	return p.network_id() if p != null else &"rail"


# XX claude-car CS1c (ATTN_28 Р11)
## Размер ригеля под путём (C_TrackSupport): ширина поперёк пути, высота, глубина вдоль. У рельсов прежние 3.0 x 0.3 x 0.8,
## C_RoadPath отдаёт ригель по ширине полотна
func support_beam_size() -> Vector3:
	return Vector3(3.0, 0.3, 0.8)


# XX claude-car CS1c
## Размер столба опоры без высоты: ширина и глубина, ю. У рельсов прежние 1.0 x 0.8
func support_pillar_size() -> Vector2:
	return Vector2(1.0, 0.8)


# XX claude-car CS1c
## Нужны ли у пути шейпы рельсов в HeadStaticBody3D (два бокса на сегмент коллизии). У дороги рельсов нет: C_RoadPath отдаёт false
func has_rail_shapes() -> bool:
	return true


# XX claude-car CS1b (ATTN_28 Р10)
## Половина ширины ложа рельефа под путём, ю: по ней считаются образцы балласта (канава в листе, автоложе поля, насыпь).
## У рельсов общая ширина балласта из настроек; C_RoadPath отдаёт половину ширины полотна
func bed_half_width() -> float:
	return Global.settings.track_ballast_segment.size.x * 0.5


# XX claude-car CS1
## Бит физического слоя основания (Ballast и HeadStaticBody3D): tracks у рельсов, roads у дороги.
## В драге основание переходит на слой ghost (on_select_layer) и видит только свой слой
func solid_layer_bit() -> int:
	return Global.active_layers([&"tracks"])


# XX claude-terra
## Насколько самая глубокая точка кривой уходит под землю, если Entity стоит в позе xf. 0 = не уходит.
## Землей считается слой 'ground' (стол, позже листы пенопласта).
func underground_depth(xf: Transform3D) -> float:
	if not curve or not path_node or not entity.is_inside_tree():
		return 0.0
	var space := entity.get_world_3d().direct_space_state
	var worst := 0.0
	var tunnel := allows_underground()
	for c in all_curves():   # XX claude-switch: у стрелки и кросса проверяем все маршруты
		var length := c.get_baked_length()
		var n := maxi(2, ceili(length / 4.0) + 1)
		for i in n:
			var p: Vector3 = xf * (path_node.position + c.sample_baked(length * i / (n - 1)))
			if tunnel:
				# XX claude-terra T6: тоннельный трак листы землей не считает, только стол (y = 0)
				worst = maxf(worst, 0.0 - p.y)
				continue
			var q := PhysicsRayQueryParameters3D.create(Vector3(p.x, 1000.0, p.z), Vector3(p.x, -1000.0, p.z),
					Global.active_layers(['ground']))
			var hit := space.intersect_ray(q)
			var gy := 0.0
			if not hit.is_empty():
				gy = hit.position.y
			worst = maxf(worst, gy - p.y)
	return worst


# XX claude-terra T5
## Плоский горизонтальный трак: без уклона и не flex. Только такой трак подгоняет под себя листы
## пенопласта (магнит верха листа и обрезка под балласт). У пандусов и flex низ балласта наклонный
func is_flat() -> bool:
	# XX claude-switch: стрелка (несколько маршрутов) под листы пенопласта пока не подгоняется
	return rise == 0.0 and pitch == 0.0 and not has_comp(C_FlexShape) and routes.size() <= 1


# XX claude-terra T5
## Низ балласта в мире. Origin плоского трака = низ балласта
func bottom_y() -> float:
	return entity.global_position.y


# XX claude-terra T6
## Тоннельный трак (C_Tunnel): может уходить под листы пенопласта
## H5c. Участвует ли трак в автоложе: режим не OFF и нет флага U
func has_bed() -> bool:
	return bed_mode != BedMode.OFF and not allows_underground()


## H5c. Откос бортов ложа этого трака: AUTO это общий field_bed_run, STRIP свой или field_bed_strip_run
func bed_run() -> float:
	if bed_mode == BedMode.STRIP:
		return clampf(bed_steep if bed_steep > 0.0 else float(Global.settings.field_bed_strip_run), BED_STEEP_MIN, BED_STEEP_MAX)
	return float(Global.settings.field_bed_run)


func set_bed_mode(mode: int) -> void:
	var m := clampi(mode, BedMode.AUTO, BedMode.OFF)
	if m == bed_mode:
		return
	bed_mode = m
	_bed_changed()


func set_bed_steep(run: float) -> void:
	var v := clampf(run, BED_STEEP_MIN, BED_STEEP_MAX)
	if is_equal_approx(v, bed_steep):
		return
	bed_steep = v
	_bed_changed()


## Рельеф пересчитает ложе (C_TrackSupport.on_bed_changed, отложено)
func _bed_changed() -> void:
	if entity != null:
		entity.send_event("on_bed_changed", {})


## H5c. Панель «Вид»: режим ложа и откос бортов
func get_info_sections() -> Array[InfoSection]:
	return [InfoSection.make("Ложе трака", [
		InfoSection.list("Ложе", [BedMode.AUTO, BedMode.STRIP, BedMode.OFF], ["Авто", "Только полоса", "Выкл"],
				Callable(self, "_get_bed_mode"), Callable(self, "_set_bed_mode_row")),
		InfoSection.slider("Откос борта полосы, ю на 1 ю высоты", BED_STEEP_MIN, BED_STEEP_MAX, 0.01,
				Callable(self, "_get_bed_steep"), Callable(self, "_set_bed_steep_row")),
	])]


func _get_bed_mode() -> Variant:
	return bed_mode


func _set_bed_mode_row(v: Variant) -> void:
	set_bed_mode(int(v))


func _get_bed_steep() -> float:
	return clampf(bed_steep if bed_steep > 0.0 else float(Global.settings.field_bed_strip_run), BED_STEEP_MIN, BED_STEEP_MAX)


func _set_bed_steep_row(v: float) -> void:
	set_bed_steep(v)


func allows_underground() -> bool:
	return has_comp(C_Tunnel)


# XX claude-terra T6
## Событие: переключить тоннельный флаг. Шлют SelectTool (выбранный трак) и BuildTool (призрак)
func on_tunnel_toggle(_d: Dictionary) -> void:
	if has_comp(C_Tunnel):
		entity.remove_component(C_Tunnel)
	else:
		entity.add_component(C_Tunnel.new())


# XX claude-terra T6
## Событие: задать тоннельный флаг явно {"on": bool}. BuildTool применяет режим к новому призраку
func on_tunnel_set(d: Dictionary) -> void:
	var on := bool(d.get("on", false))
	if on and not has_comp(C_Tunnel):
		entity.add_component(C_Tunnel.new())
	elif not on and has_comp(C_Tunnel):
		entity.remove_component(C_Tunnel)


# XX claude-terra T5, T6
## Образцы вдоль кривой для обрезки листов: края балласта в плане и низ балласта в мире.
## Каждый элемент: {"l": Vector2, "r": Vector2, "y": float} (мировые x, z левого и правого края, мировая Y).
## Шаг по умолчанию 2 ю
func ballast_samples(step: float = 2.0) -> Array[Dictionary]:
	var res: Array[Dictionary] = []
	if not curve or not path_node or not entity.is_inside_tree():
		return res
	var half: float = bed_half_width()   # XX claude-car CS1b: было track_ballast_segment.size.x * 0.5
	var length := curve.get_baked_length()
	var n := maxi(2, ceili(length / step))
	# Поза path_node в мире считаем от Entity и локальной позы path_node, а не path_node.to_global():
	# path_node добавлен в on_entity_ready последним потомком, при удалении трака и закрытии игры он выходит
	# из дерева РАНЬШЕ, чем сработает C_TrackSupport._exit_tree, и to_global() даёт ошибку !is_inside_tree()
	var xf: Transform3D = entity.global_transform * path_node.transform
	for i in n + 1:
		var t := curve.sample_baked_with_rotation(length * i / n)
		var p := xf * t.origin
		var fwd := xf.basis * -t.basis.z
		fwd.y = 0.0
		if fwd.length_squared() < 0.0001:
			continue
		var side := Vector3.UP.cross(fwd.normalized())
		res.append({
			"l": Vector2(p.x + side.x * half, p.z + side.z * half),
			"r": Vector2(p.x - side.x * half, p.z - side.z * half),
			"y": p.y})
	return res


# XX claude-terra T5
## Контур балласта в плане (мировые x, z): полоса шириной с балласт вдоль кривой.
## Для магнита листа и уведомлений. Вершины идут вдоль левого края вперед, вдоль правого назад
func footprint_world() -> PackedVector2Array:
	var res := PackedVector2Array()
	var s := ballast_samples()
	for d in s:
		res.append(d["l"])
	for i in range(s.size() - 1, -1, -1):
		res.append(s[i]["r"])
	return res


# XX claude-switch ===== Маршруты (стрелки) =====
## Стрелка = несколько кривых в системе координат одного Path3D с общим носком. curve / path_node всегда
## указывают на АКТИВНЫЙ маршрут, поэтому вагон (C_Bogie, C_Chassis, C_TrainDraggable) видит только его
## и ничего не знает о стрелках. Геометрии целиком (опоры, сокеты, коллизии) нужен all_curves().
## Обычный трак: routes пуст, ничего не меняется. Кривые строит C_SwitchShape, переключает C_Switch.
var routes: Array[Curve3D] = []
var active_route := 0
## Кросс: все маршруты активны одновременно, вагон едет по своему (номер хранит тележка, BogieData.route).
## У стрелки false: маршрут один на всех, активный
var parallel_routes := false
## XX claude-car CS4g: маршрут на развилке выбирает сама машина при въезде (в её состоянии хранится номер), а не стрелка за всех. Включают навесы дороги с приводом перевода (C_RoadDevices)
var vehicle_routes := false
## XX claude-car CS4h: зоны слияния маршрутов куска (выезд из кармана остановки на главную). Каждая: {route, main, r_from, r_to, m_from, m_to}: ветка route сливается в маршрут main,
## расстояния по своей кривой (r_ у ветки, m_ у главной). Машина на ветке перед зоной уступает машинам главного маршрута (зона конфликта `ConflictZone`, C3)
var merges: Array[Dictionary] = []
## XX claude-car C3: зоны конфликта по времени, построенные из `merges` (ConflictZone). Пересобираются, когда меняется число зон слияния
var _zones: Array[ConflictZone] = []
var _zones_n := -1


func conflict_zones() -> Array[ConflictZone]:
	if _zones_n != merges.size():
		_zones = []
		for m in merges:
			_zones.append(ConflictZone.from_merge(m))
		_zones_n = merges.size()
	return _zones
## XX claude-car R3: полосы машин двустороннего куска слева направо (смещённые копии главной кривой, их строит C_RoadLanes по стилю дороги).
## Главная кривая остаётся осью: меш, коллизия, опоры, сокеты. Номер маршрута машины это номер полосы, curve_of, entry_route и route_at работают по полосам.
## lane_dirs: направление по полосе, 1 вперёд (A -> B), -1 назад, 0 любое. Меньше двух полос: кусок обычный
var lanes: Array[Curve3D] = []
var lane_dirs: Array[int] = []


## Задать маршруты стрелки. Маршрут 0 уже построен как базовая кривая (длина по прямой), его заменяем той же формой
func set_routes(list: Array[Curve3D], active: int = 0, parallel: bool = false) -> void:
	routes = list
	parallel_routes = parallel
	active_route = clampi(active, 0, maxi(list.size() - 1, 0))
	_activate_route(false)
	entity.send_event("on_routes_changed", {})


## Сделать маршрут активным. Не шлет on_curve_changed (это событие flex: двигает сокеты и пересобирает меш)
func set_active_route(i: int) -> bool:
	if i < 0 or i >= routes.size():
		return false
	if i == active_route:
		return true
	active_route = i
	_activate_route(true)
	return true


func _activate_route(notify: bool) -> void:
	if routes.is_empty():
		return
	curve = routes[active_route]
	if path_node:
		path_node.curve = curve
	_bake_radii()   # радиус по длине нужен C_Chassis (сход в кривой): у ответвления он другой
	if notify:
		entity.send_event("on_route_activated", {"route": active_route})


func is_multi_route() -> bool:
	return routes.size() > 1


## Вся геометрия трака: у обычного трака одна кривая, у стрелки все маршруты
func all_curves() -> Array[Curve3D]:
	if routes.size() > 1:
		return routes
	var one: Array[Curve3D] = [curve]
	return one


## Можно ли въехать на этот трак из точки gpos (мир). Обычному траку всегда да (как раньше).
## Стрелке только у концов активного маршрута: со стороны неактивной ветки въезд закрыт (иначе тележку
## спроецировало бы в середину активной кривой)
func accepts_entry(gpos: Vector3, tol: float = 1.0) -> bool:
	return entry_route(gpos, tol) >= 0


## Кривая для тележки с номером маршрута r. Кроссу (parallel_routes) отдает кривую этого маршрута,
## всем остальным активную (curve): номер игнорируется, поэтому обычные траки и стрелки работают как раньше
func curve_of(r: int) -> Curve3D:
	if lanes.size() > 1 and r >= 0 and r < lanes.size():
		return lanes[r]
	if (parallel_routes or vehicle_routes) and r >= 0 and r < routes.size():
		return routes[r]
	return curve


## Маршрут, на который попадает тележка, въезжая в точку gpos (мир). -1 = въезд закрыт.
## Обычный трак: 0. Стрелка: 0, если gpos у конца активного маршрута. Кросс: маршрут, у конца которого gpos
func entry_route(gpos: Vector3, tol: float = 1.0) -> int:
	if has_lanes() and path_node != null:   # R3: въезд на полосу, у конца которой лежит точка
		for i in lanes.size():
			if _near_ends(lanes[i], gpos, tol):
				return i
		return -1
	if routes.size() <= 1 or curve == null or path_node == null:
		return 0
	if parallel_routes or vehicle_routes:
		for i in routes.size():
			if _near_ends(routes[i], gpos, tol):
				return i
		return -1
	return 0 if _near_ends(curve, gpos, tol) else -1


## Маршрут, ближайший к точке (в системе path_node). Нужен при посадке вагона на кросс. Остальным 0
func route_at(local_pos: Vector3) -> int:
	if has_lanes():   # R3: ближайшая полоса
		var bl := 0
		var bd := INF
		for i in lanes.size():
			var dl := lanes[i].get_closest_point(local_pos).distance_to(local_pos)
			if dl < bd:
				bd = dl
				bl = i
		return bl
	if not (parallel_routes or vehicle_routes) or routes.size() < 2:
		return 0
	var best := 0
	var best_d := INF
	for i in routes.size():
		var d := routes[i].get_closest_point(local_pos).distance_to(local_pos)
		if d < best_d:
			best_d = d
			best = i
	return best


## Двусторонний кусок: есть полосы машин (R3)
func has_lanes() -> bool:
	return lanes.size() > 1


## Номер маршрута выбирает машина (развилка с приводом или полоса), а не стрелка за всех
func per_vehicle_route() -> bool:
	return vehicle_routes or has_lanes()


## Направление движения по полосе r: 1 вперёд, -1 назад, 0 любое
func lane_dir(r: int) -> int:
	return lane_dirs[r] if r >= 0 and r < lane_dirs.size() else 0


func set_lanes(list: Array[Curve3D], dirs: Array[int]) -> void:
	lanes = list
	lane_dirs = dirs
	if entity != null:
		entity.send_event("on_lanes_changed", {})


## Номера маршрутов, у концов которых лежит точка gpos (мир). У развилки на входе их несколько: маршруты начинаются в одной точке
func routes_near(gpos: Vector3, tol: float = 1.0) -> Array[int]:
	var res: Array[int] = []
	if path_node == null:
		return res
	for i in routes.size():
		if _near_ends(routes[i], gpos, tol):
			res.append(i)
	return res


func _near_ends(c: Curve3D, gpos: Vector3, tol: float) -> bool:
	var l := c.get_baked_length()
	var a := path_node.to_global(c.sample_baked(0.0))
	var b := path_node.to_global(c.sample_baked(l))
	return gpos.distance_to(a) <= tol or gpos.distance_to(b) <= tol


## XX claude-car CS6 E2: сдвиг зоны профиля поперёк по длине (штаны: ноги расходятся). Callable(индекс зоны, доля длины 0..1) -> float, ю вправо. Пустой: без сдвига
func zone_shift_fn() -> Callable:
	return Callable()


## XX claude-car CS6 E2: своя коллизия основания вместо одной полосы стиля: [{curve, width}] (штаны: по коробке вдоль каждой ноги). Пусто: по главной кривой
func leg_collision() -> Array[Dictionary]:
	return []


## XX claude-car CS6 E2: свои кривые полос по смещениям осей полос стиля (C_RoadLanes). Пусто: копии главной кривой со сдвигом
func make_lane_curves(_offs: Array[float]) -> Array[Curve3D]:
	return []


## XX claude-car CS6 E2: полоса въезда в точку gpos (мир) с учётом направления полосы: въехать можно только туда, куда полоса идёт от этого края.
## Если у точки есть полоса, но она идёт навстречу (штанина выезда с двусторонней дороги), въезд закрыт: -1. fallback: результат entry_route (без полос)
func lane_for_entry(gpos: Vector3, tol: float, fallback: int) -> int:
	if not has_lanes() or path_node == null:
		return fallback
	var near := false
	for i in lanes.size():
		var c := lanes[i]
		var d := lane_dir(i)
		var a := path_node.to_global(c.sample_baked(0.0))
		var b := path_node.to_global(c.sample_baked(c.get_baked_length()))
		var at_a := gpos.distance_to(a) <= tol
		var at_b := gpos.distance_to(b) <= tol
		near = near or at_a or at_b
		if (at_a and d != -1) or (at_b and d != 1):
			return i
	return -1 if near else fallback


## XX claude-car CS6 E1: свои точки стыка вместо концов кривых: [{pos, dir}] в координатах кривой, dir смотрит наружу. Пусто: сокеты по концам маршрутов
func socket_points() -> Array[Dictionary]:
	return []


# -----HELPERS------
### Универсальный рекурсивный поиск ноды по имени
func _find_node_recursive(node: Node, target_name: String) -> Node:
	if node.name == target_name: 
		return node
	for child in node.get_children():
		var found = _find_node_recursive(child, target_name)
		if found: 
			return found
	return null
	
func _find_ballast_recursive(node: Node) -> Area3D:
	if node.name == 'Ballast' :	return node
	
	for child in node.get_children():
		var found = _find_ballast_recursive(child)
		if found:
			return found
	return null


## Меняет активный слой объекта при перетаскивании
func _sync_track_shadows() -> void:
	if entity != null and entity.is_inside_tree():
		TrackShadows.apply(entity)


func _on_track_shadows_changed(_on: bool) -> void:
	_sync_track_shadows()


func on_select_layer(_data):
	# нужные слои (collision_layer / collision_mask)
	#area.set_collision_layer_value(3, true) # вкл этот слой 
	var solid := solid_layer_bit()   # XX claude-car CS1: у рельсов слой 3 (tracks), у дороги roads
	if _data.enabled:
		ballast_node.collision_layer =  1 << 10	# заменяет активный слой на 11
		ballast_node.collision_mask = solid # гост видит только слой своей сети
		
		head_node.collision_layer =  1 << 10	# заменяет активный слой на 11
		head_node.collision_mask = solid
		#headl_node.collision_layer =  1 << 10	# заменяет активный слой на 11
		#headr_node.collision_layer =  1 << 10	# заменяет активный слой на 11
		#headl_node.collision_mask = 1 << 2 # гост видит только 3 слой
		#headr_node.collision_mask = 1 << 2 # гост видит только 3 слой
	else:
		ballast_node.collision_layer = solid 	# заменяет активный слой на слой основания
		ballast_node.collision_mask = solid
		head_node.collision_layer =  solid
		head_node.collision_mask = solid
		#headl_node.collision_layer =  1 << 2	# заменяет активный слой на 11
		#headr_node.collision_layer =  1 << 2	# заменяет активный слой на 11
		#headl_node.collision_mask = 1 << 2 # гост видит только 3 слой
		#headr_node.collision_mask = 1 << 2 # гост видит только 3 слой
	pass


func get_length() -> float:
	return snapped(radius * deg_to_rad(deg), 0.1) if deg !=0.0 else snapped(radius,0.1)


# Больше не ищем, только генерация
#func _find_path3d_recursive(node: Node) -> Path3D:
	#if node is Path3D:
		#return node
	#for child in node.get_children():
		#var found = _find_path3d_recursive(child)
		#if found:
			#return found
	#return null
