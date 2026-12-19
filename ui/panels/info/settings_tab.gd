class_name InfoSettingsTab extends InfoTab

###########################
## Вкладка «Настройки» (ATTN_17 U5a.4): то, что у объекта можно настраивать
###########################
## Хозяин блоков (как «Вид»): блоки это бывшие вкладки, встроенные через InfoTab.embed, подвал у них общий.
##   Питание трака (InfoTrackPowerTab, W10n), Стрелка (InfoSwitchTab), Навесы дороги (InfoRoadDevicesTab, CS4c), Контроллер дорог (InfoRoadControllerTab, CS4f), Цифровой контроллер (InfoDigitalControllerTab, B1), Машина (InfoRoadVehicleTab, CS4g), Стол (InfoTableTab), Провод (InfoDevicesTab), Коммутатор (InfoSwitchboxTab), Лист пенопласта: толщина (InfoFoamSettingsTab, W10p), секции компонентов: привод трака и линия финиша (InfoSectionsTab, W10p).
## Вкладка видна, если у цели подходит хоть один блок.


func _setup() -> void:
	_blocks_box = make_page("Настройки")
	_embed_blocks([InfoTrackPowerTab.new(), InfoSwitchTab.new(), InfoRoadDevicesTab.new(), InfoRoadControllerTab.new(), InfoDigitalControllerTab.new(), InfoRoadVehicleTab.new(), InfoTableTab.new(), InfoDevicesTab.new(), InfoSwitchboxTab.new(), InfoFoamSettingsTab.new(), InfoSectionsTab.new()])   # XX claude-car CS4c: Навесы


func can_show(entity: Entity) -> bool:
	return entity != null and _blocks_can_show(entity)


func _on_bind() -> void:
	footer_clear()
	_bind_blocks()


func _on_unbind() -> void:
	_unbind_blocks()


func refresh() -> void:
	_refresh_blocks()


func components_changed() -> void:
	if target != null:
		_bind_blocks()
		panel.refresh_tab_visibility()
