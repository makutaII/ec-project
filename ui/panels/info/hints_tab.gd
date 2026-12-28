class_name InfoHintsTab extends InfoTab

###########################
## Вкладка «Подсказки» (ATTN_17 U5a.5): развёрнутая подсказка выбранного объекта
###########################
## Вид в сцене layouts/hints_tab.tscn (ATTN_17 §17.10), строки rows/hint_line и hint_key. Три части: описание объекта, строки характеристик (контракт HoverLines, те же, что в подсказке
## при наведении, но все) и клавиши, которые подходят объекту в текущем режиме (Hints.selected_rows).
## Видна у любого объекта с паспортом. Живая: части пересобираются, только когда их содержимое изменилось.

## Вид строки HoverLines -> вариация темы (пусто: обычный цвет)
const LINE_VARIATIONS := {&"info": &"", &"dim": &"LabelDim", &"ok": &"LampOn", &"warn": &"LampWarn", &"bad": &"LampBad"}

const LAYOUT := preload("res://ui/panels/info/layouts/hints_tab.tscn")
const LINE := preload("res://ui/panels/info/rows/hint_line.tscn")
const KEY := preload("res://ui/panels/info/rows/hint_key.tscn")

var _layout: Control
var _sig := ""


func _setup() -> void:
	_layout = make_layout_page("Подсказки", LAYOUT)


func can_show(entity: Entity) -> bool:
	return entity != null and entity.has_comp(C_Identity)


func _on_bind() -> void:
	_sig = ""
	refresh()


func refresh() -> void:
	if target == null or not is_instance_valid(target):
		return
	var identity := target.get_comp(C_Identity) as C_Identity
	if identity == null:
		return
	var description := identity.get_description()
	var lines := HoverLines.collect(target)
	var rows := Hints.selected_rows(identity.get_category(), target.has_comp(C_Switch))
	var sig := _signature(description, lines, rows)
	if sig == _sig:
		return
	_sig = sig
	_rebuild(description, lines, rows)


func _signature(description: String, lines: Array[Dictionary], rows: Array) -> String:
	var parts: PackedStringArray = [description]
	for l in lines:
		parts.append("%s|%s" % [l.kind, l.text])
	for r in rows:
		parts.append("%s|%s" % [r[0], r[1]])
	return "\n".join(parts)


func _rebuild(description: String, lines: Array[Dictionary], rows: Array) -> void:
	var list := _layout.get_node("%Lines")
	var keys := _layout.get_node("%Keys")
	for box: Node in [list, keys]:
		for c in box.get_children():   # в том числе образцы из сцены
			box.remove_child(c)
			c.queue_free()
	(_layout.get_node("%DescGroup") as Control).visible = description != ""
	(_layout.get_node("%Description") as Label).text = description
	(_layout.get_node("%LinesGroup") as Control).visible = not lines.is_empty()
	for l in lines:
		var label := _line(String(l.text))
		var variation: StringName = LINE_VARIATIONS.get(l.kind, &"")
		if variation != &"":
			label.theme_type_variation = variation
		list.add_child(label)
	(_layout.get_node("%KeysGroup") as Control).visible = not rows.is_empty()
	for r in rows:
		var chip := KEY.instantiate() as Control
		(chip.get_node("%Key") as Label).text = String(r[0])
		keys.add_child(chip)
		keys.add_child(_line(String(r[1])))
	(_layout.get_node("%Empty") as Control).visible = description == "" and lines.is_empty() and rows.is_empty()


func _line(text: String) -> Label:
	var label := LINE.instantiate() as Label
	label.text = text
	return label
