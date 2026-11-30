class_name SparkTuning extends Resource

###################################
## Настройки искр из-под буксующих колёс вагона (WheelSparks)
###################################
## Лежит в WagonConfig.spark_tuning (пусто: значения по умолчанию ниже). У вагона своя копия (C_Bogie.spark_tuning),
## её правит F3 (вкладка Tuning, группа «Искры»), кнопка «В паспорт» пишет сюда. Единицы: метры и секунды прототипа.

## Пробуксовка (0..1: скорость срыва / 3 м/с), с которой идут искры
@export_range(0.0, 1.0, 0.01) var threshold: float = 0.15
## Сколько частиц на колёсную пару при полной пробуксовке
@export_range(1, 200) var amount: int = 12
## Время жизни искры, с
@export var lifetime: float = 0.45
## Размер искры (сторона квадрата), м
@export var size: float = 0.08
## Скорость вылета, м/с
@export var speed_min: float = 8.0
@export var speed_max: float = 12.0
## Высота вылета: подъём направления над горизонталью при отлёте назад (направление = (0, height, 1)). 0 вдоль рельса, 1 под 45°
@export var height: float = 0.7
## Разброс направления, °
@export var spread_deg: float = 25.0
## Гравитация искр, м/с²
@export var gravity: float = 9.8
## Яркость: множитель HDR-цвета (для glow)
@export var brightness: float = 1.0
## Дальше от камеры искры не рисуются, м
@export var visible_range: float = 120.0
