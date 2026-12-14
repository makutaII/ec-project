class_name WireIslands extends RefCounted

# XX claude-wire W10a (новый файл)
#####################
## Острова проводки (ATTN_23 §23.12.3, шаг W10a)
#####################
## Остров это связная группа клемм, соединённых проводами: один электрический узел. Вид клеммы здесь только ярлык, остров от него не зависит:
## провод между рельсами и шиной склеивает их в один остров, и именно это смешение (шаги W10b до W10f) разбирает дальше.
## Связи приборов (переключатель, предохранитель, кнопка, клеммник) остров не склеивают: через них идёт прежний DeviceGraph.drive и trace
## (решение D-5: в первой версии остров только по проводам).
##
## Собирается в PGM._solve_wiring() вместе с DeviceGraph из тех же проводов (допустимых по правилам, W10r) и лежит в `PGM.islands`.
## Расчёт и поведение не меняет: это основа для классификации смешения. Ядро на RefCounted: проверяется F6 без игры.
## Идентификаторы островов 0, 1, 2 … выдаются по порядку первого появления клеммы и меняются при каждой пересборке.

var _parent: Dictionary = {}     # PowerTerminal -> PowerTerminal (union-find, корень указывает на себя)
var _wires: Array = []           # провода как пары [a, b, wire или null]
var _dirty := true
var _id_of: Dictionary = {}      # PowerTerminal -> id острова
var _terms: Array = []           # id -> Array[PowerTerminal]
var _island_wires: Array = []    # id -> Array (провода острова, как переданы в add_wire)


func clear() -> void:
	_parent.clear()
	_wires.clear()
	_id_of.clear()
	_terms.clear()
	_island_wires.clear()
	_dirty = false


## Добавить провод между клеммами a и b. wire это объект провода (C_Wire) для запросов `wires(id)`, можно null
func add_wire(a: PowerTerminal, b: PowerTerminal, wire: Object = null) -> void:
	if a == null or b == null or a == b:
		return
	if not _parent.has(a):
		_parent[a] = a
	if not _parent.has(b):
		_parent[b] = b
	var ra := _find(a)
	var rb := _find(b)
	if ra != rb:
		_parent[ra] = rb
	_wires.append([a, b, wire])
	_dirty = true


## Число островов
func count() -> int:
	_build()
	return _terms.size()


## Номер острова клеммы, -1: у клеммы нет проводов (она не входит ни в один остров)
func island_of(t: PowerTerminal) -> int:
	_build()
	return int(_id_of.get(t, -1))


## Клеммы соединены проводами (одна и та же клемма сама с собой нет, если проводов у неё нет)
func connected(a: PowerTerminal, b: PowerTerminal) -> bool:
	var ia := island_of(a)
	return ia >= 0 and ia == island_of(b)


func terminals(id: int) -> Array:
	_build()
	return (_terms[id] as Array).duplicate() if id >= 0 and id < _terms.size() else []


## Провода острова
func wires(id: int) -> Array:
	_build()
	return (_island_wires[id] as Array).duplicate() if id >= 0 and id < _island_wires.size() else []


## Клеммы острова с ролью SRC (выводы пульта рельсов, шины, контроллер дорог)
func sources(id: int) -> Array:
	return _by_roles(id, [PowerTerminal.Role.SRC])


## Клеммы острова с ролью SINK (клипы, входы потребителей)
func sinks(id: int) -> Array:
	return _by_roles(id, [PowerTerminal.Role.SINK])


## Клеммы приборов (вход и выход коммутатора, клеммника)
func device_terminals(id: int) -> Array:
	return _by_roles(id, [PowerTerminal.Role.DEV_IN, PowerTerminal.Role.DEV_OUT])


## Виды клемм острова без повторов (PowerTerminal.Kind). roles: пусто значит все роли
func kinds(id: int, roles: Array = []) -> Array:
	var res: Array = []
	for t in (terminals(id) if roles.is_empty() else _by_roles(id, roles)):
		if not res.has((t as PowerTerminal).kind):
			res.append((t as PowerTerminal).kind)
	return res


func _by_roles(id: int, roles: Array) -> Array:
	var res: Array = []
	for t in terminals(id):
		if roles.has((t as PowerTerminal).role):
			res.append(t)
	return res


func _find(t: PowerTerminal) -> PowerTerminal:
	var r := t
	while _parent[r] != r:
		_parent[r] = _parent[_parent[r]]   # сжатие пути
		r = _parent[r]
	return r


func _build() -> void:
	if not _dirty:
		return
	_dirty = false
	_id_of.clear()
	_terms.clear()
	_island_wires.clear()
	var root_id: Dictionary = {}   # корень -> id
	for w in _wires:
		for t in [w[0], w[1]]:
			var root := _find(t)
			if not root_id.has(root):
				root_id[root] = _terms.size()
				_terms.append([])
				_island_wires.append([])
			var id: int = root_id[root]
			if not _id_of.has(t):
				_id_of[t] = id
				(_terms[id] as Array).append(t)
		var wid: int = root_id[_find(w[0])]
		(_island_wires[wid] as Array).append(w[2])
