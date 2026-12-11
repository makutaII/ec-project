extends Node

# XX claude-wire W9d (новый файл)
## ATTN_23 W9d: каталог режима Operate. Запуск: открыть tests/operate_catalog_test.tscn и нажать F6.
## Результат в Output: во всех строках OK, в конце ИТОГ: OK.
## Проверяет: у Operate одна категория «Controllers» (бывшая «DC Controllers», «DCC Controllers» стала тегом dcc), она открывается сразу
## на теге switch, тега wire в каталоге нет (кнопка «Провод» стоит над категориями), паспорт «Провода» остался загружаемым.

var _bad := 0


func check(label: String, cond: bool, detail: String = "") -> void:
	if not cond:
		_bad += 1
	print("  %s %s %s" % ["OK " if cond else "ОШИБКА", label, detail])


func _ready() -> void:
	print("### operate_catalog_test")
	print("== 1. Категории Operate")
	var provider := EntityCatalogProvider.new(&"operate")
	var cats := provider.get_categories()
	check("одна категория", cats.size() == 1, str(cats.size()))
	check("это dc_controller с названием Controllers", cats.size() == 1 and cats[0]["id"] == &"dc_controller" and cats[0]["name"] == "Controllers")
	check("категории dcc_controller больше нет", not CatalogMeta.CATEGORIES.has(&"dcc_controller") and not CatalogMeta.categories_for_mode(&"operate").has(&"dcc_controller"))
	check("категория по умолчанию в Operate: Controllers", CatalogMeta.DEFAULT_CATEGORY.get(&"operate", &"") == &"dc_controller")
	check("в других режимах категория сразу не открывается", not CatalogMeta.DEFAULT_CATEGORY.has(&"build") and not CatalogMeta.DEFAULT_CATEGORY.has(&"coaster"))

	print("== 2. Теги Controllers")
	var ids: Array = []
	for t in provider.get_tags(&"dc_controller"):
		ids.append(t["id"])
	check("есть 2d, 3d, switch", ids.has(&"2d") and ids.has(&"3d") and ids.has(&"switch"), str(ids))
	check("тега wire в каталоге нет: «Провод» это кнопка", not ids.has(&"wire"), str(ids))
	check("тег по умолчанию switch и он есть среди тегов", CatalogMeta.DEFAULT_TAG.get(&"dc_controller", &"") == &"switch" and ids.has(&"switch"))
	check("тег dcc зарезервирован в порядке тегов, подпись DCC", (CatalogMeta.TAGS[&"dc_controller"] as Array).has(&"dcc") and CatalogMeta.tag_info(&"dc_controller", &"dcc").get("name", "") == "DCC")
	var switch_buttons := provider.create_buttons(&"dc_controller", &"switch", Callable())
	check("кнопки тега switch есть", not switch_buttons.is_empty())
	for b in switch_buttons:
		b.free()

	print("== 3. Паспорт кнопки «Провод»")
	var setting := load("res://ui/dc_controllers/objects/wire_tool.tres") as EntitySetting
	check("паспорт загружается, поведение WIRE_TOOL, иконка есть", setting != null and setting.build_behavior == EntitySetting.BuildBehavior.WIRE_TOOL and setting.icon != null)
	check("в каталог не входит (hide)", setting != null and setting.hide)

	print("ИТОГ: ", "OK" if _bad == 0 else "ОШИБОК %d" % _bad)
