class_name InfoLibraryTab extends RefCounted

# XX claude-library (новый файл)
###########################
## «Открыть в Library»: правила и действие кнопки во вкладке «Сведения» (ATTN_22, этап I2)
###########################
## Не вкладка: кнопку «↗» строит InfoPanel в заголовке после названия (раньше это был блок «Исполнение» во вкладке «Вид»).
## Кнопка видна у объектов, которые есть в коллекции Library (поезда, здания, пути, декор), кроме призраков, и просит
## ModeController открыть Library на модели объекта с копией его исполнения (entity.variant): сигнал
## Global.library_edit_requested. Вернуть правку на объект можно кнопками «Применить к вагону» и «Применить ко всем
## однотипным» в Library; закрытие без применения ничего не меняет.


## Можно ли открыть объект в Library
static func can_open(entity: Entity) -> bool:
	return setting_of(entity) != null and entity.get_comp(C_Visual) != null and not entity.has_comp(C_Ghost)


## Настройка объекта, если она из коллекции Library, иначе null
static func setting_of(entity: Entity) -> EntitySetting:
	if entity == null:
		return null
	var idc := entity.get_comp(C_Identity) as C_Identity
	if idc == null or idc.setting == null or not LibraryCatalog.COLLECTION_CATEGORIES.has(StringName(idc.setting.category)):
		return null
	return idc.setting


static func open(entity: Entity) -> void:
	if entity != null and is_instance_valid(entity):
		Global.library_edit_requested.emit(entity)
