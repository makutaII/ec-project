class_name BusTerminalSetting extends PowerInputSetting

# XX claude-wire W8 (новый файл), W8b: настройка стала частным случаем PowerInputSetting
## Клемма шины аксессуаров на потребителе (C_BusTerminal): дом с лампами на шине, позже привод стрелки.
## Поля offset, nominal_v, polarity_sensitive, demand, current_a в PowerInputSetting. Паспорт house_01 хранит только offset


func _init() -> void:
	kind = PowerTerminal.Kind.ACCESSORY
