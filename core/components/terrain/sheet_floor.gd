class_name SheetFloor extends RefCounted

# XX claude-terra ATTN_31 TM2 (новый файл)
###################################
## Пол и потолок поля высот по листам, чистые функции (ATTN_31 TM2).
## Опёртый лист стоит на столе или на другом опёртом листе. Пол в точке это наибольший верх опёртых листов над ней,
## в том числе свод тоннеля и верхний лист П-образной сборки. Неопёртый лист пол не поднимает, он потолок.
## Интервалы это Vector2(низ, верх) сплошных участков листов над точкой по мировой Y.
###################################

const EPS := 0.001


## Какие листы опёрты (1) и какие нет (0). bases: низ листа по мировой Y. rests(i, j) -> bool: лист i лежит на листе j
## (у j есть твёрдое тело под низом i с перекрытием по площади)
static func supported(bases: PackedFloat32Array, rests: Callable) -> PackedByteArray:
	var res := PackedByteArray()
	res.resize(bases.size())
	var order: Array = range(bases.size())
	order.sort_custom(func(a: int, b: int) -> bool: return bases[a] < bases[b])   # опора всегда ниже: хватает одного прохода
	for i: int in order:
		if bases[i] <= EPS:
			res[i] = 1
			continue
		for j in bases.size():
			if res[j] == 1 and bases[j] < bases[i] - EPS and bool(rests.call(i, j)):
				res[i] = 1
				break
	return res


## Vector2(пол, потолок). solid: интервалы опёртых листов, free: неопёртых. Потолок INF, если над полом листов нет
static func limits(solid: Array[Vector2], free: Array[Vector2]) -> Vector2:
	var y := 0.0
	for iv in solid:
		y = maxf(y, iv.y)
	var top := INF
	for iv in free:
		if iv.x > y + EPS:
			top = minf(top, iv.x)
	return Vector2(y, top)


## Есть ли пустота под полом floor_y: сплошная цепочка от стола по интервалам solid до пола не доходит
static func is_void(solid: Array[Vector2], floor_y: float) -> bool:
	var y := 0.0
	var moved := true
	while moved:
		moved = false
		for iv in solid:
			if iv.x <= y + EPS and iv.y > y + EPS:
				y = iv.y
				moved = true
	return floor_y > y + EPS
