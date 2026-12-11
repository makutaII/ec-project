class_name PowerDeviceSetting extends ComponentSettings

# XX claude-wire W9f (новый файл)
## Основа настроек пульта и устройств питания: внешний вид из сцены в конфиге, как у вагонов и траков.
## Сцены нет: корпус строится кодом из примитивов. Сцена есть: она заменяет корпус, органы и клеммы встают на её метки
## (Term_<ключ>, Ctl, Ctl_<ключ>, Btn_*, Lamp_*, Body), см. PowerScene.

@export var scene: PackedScene
