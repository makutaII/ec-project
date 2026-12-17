extends DCController

########################
## Контроллер 1 
########################

## Этот контроллер самая простая версия, хоть и наследует из pwm 
## переключение контура для дебага , в релизе выключить
##
## Ручка управляется нодой HandlePower, 
## начальное положение и размер картинки - Handle_texture
##
## Меняет текущее значение повер из положения ручки и позиции sign_power
## Выдает сигнал для PowerController с контуром(только + ) питанием на нем

func _ready() -> void:
	super()
	## TODO Это есть в род классе, можно убрать?
	$DirectionSliderLabels.visible = !rotation_with_direction
	$DirectionSlider.visible = !rotation_with_direction


## Подписи этого дизайна (расчёт и отправка команды в базовом current_power_local)
func _show_power() -> void:
	if power_local > 0 :
		%DirectionLabel.text = '🠊'
	elif power_local < 0 :
		%DirectionLabel.text = '🠈'
	else:
		%DirectionLabel.text = '-'
	%PowerLabel.text = str(power_local) + '%'
	%ContourLabel.text = 'C: ' + str(active_contour)
