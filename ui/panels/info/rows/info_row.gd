@tool
class_name InfoRow extends Container

###########################
## Шаблон строки инфопанели (ATTN_17 §17.10). Вид задаётся сценой row_*.tscn, значения и действия ставит InfoSectionView.
###########################
## Код находит части строки по уникальным именам: %Caption (подпись, необязательна), %Control (элемент строки),
## %Spin (поле числа у ползунка, необязательно), %Picker (кнопка палитры у цвета).

## Тип строки InfoSection: label, toggle, button, slider, list, pick, color
@export var kind: StringName = &"label"
## Подпись. В сцене раскладки это образец, в игре её заменяет подпись из данных. У строки-кнопки это текст кнопки
@export var caption: String = "":
	set(value):
		caption = value
		_apply_caption()


func _ready() -> void:
	_apply_caption()


func _apply_caption() -> void:
	if caption.is_empty():
		return
	var label := get_node_or_null("%Caption") as Label
	if label != null:
		label.text = caption
		label.tooltip_text = caption
		return
	var button := get_node_or_null("%Control") as Button
	if button != null and kind == &"button":
		button.text = caption
