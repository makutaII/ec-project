class_name C_SupplyTerminal extends C_PowerInput

# XX claude-wire W8b (новый файл)
## Входная клемма питающей сети на объекте (пульт, шина, блок питания): клемма SUPPLY, провод идёт от розетки или блока питания (источник
## вида SUPPLY, напряжение сети). Правило «физическая проводка обязательна» вместе с supply_required: пульт с needs_supply без провода до сети
## мёртв, даже если сеть включена (PGM._update_supply). Без компонента пульт питается от сети виртуально, как раньше.


func _init() -> void:
	kind = PowerTerminal.Kind.SUPPLY
	key = &"supply"


func _comp_name() -> String:
	return "C_SupplyTerminal"
