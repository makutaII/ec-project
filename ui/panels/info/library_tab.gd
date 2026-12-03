class_name InfoLibraryTab extends InfoTab

# XX claude-library (новый файл)
###########################
## Блок «Исполнение» во вкладке «Вид»: открыть выбранный объект в Library с его исполнением (ATTN_22, этап I2)
###########################
## Встроен в InfoVisualTab (embed), создаётся кодом. Виден у объектов, которые есть в коллекции Library (поезда, здания, пути, декор),
## кроме призраков. Кнопка просит ModeController открыть Library на модели объекта с копией его исполнения (entity.variant):
## сигнал Global.library_edit_requested. Вернуть правку на объект можно кнопками «Применить к вагону» и «Применить ко всем
## однотипным» в Library; закрытие без применения ничего не меняет.

var _btn: Button


func _setup() -> void:
	var box := make_page("Исполнение")
	block_heading(box, "Исполнение (Library)")
	_btn = Button.new()
	_btn.text = "Открыть в Library"
	_btn.tooltip_text = "Открыть эту модель в Library с её текущим исполнением: докрасить, поставить надписи, потом применить обратно к этому объекту или ко всем однотипным"
	_btn.pressed.connect(_on_open_pressed)
	box.add_child(_btn)


func can_show(entity: Entity) -> bool:
	return setting_of(entity) != null and entity.get_comp(C_Visual) != null and not entity.has_comp(C_Ghost)


## Настройка объекта, если она из коллекции Library, иначе null
static func setting_of(entity: Entity) -> EntitySetting:
	if entity == null:
		return null
	var idc := entity.get_comp(C_Identity) as C_Identity
	if idc == null or idc.setting == null or not LibraryCatalog.COLLECTION_CATEGORIES.has(StringName(idc.setting.category)):
		return null
	return idc.setting


func _on_open_pressed() -> void:
	if target != null and is_instance_valid(target):
		Global.library_edit_requested.emit(target)
