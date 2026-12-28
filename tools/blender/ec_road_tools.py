"""ec_road_tools: помощник Blender для экспорта объектов автодорог в ec-project (ATTN_28 D8, шпаргалка: tools/blender/CHEATSHEET_ROAD.md).

Как пользоваться
  1. В Blender открыть вкладку Scripting, Open, выбрать этот файл, Run Script. В 3D-окне справа (клавиша N) появится вкладка «EC Road».
     Постоянно: Edit, Preferences, Add-ons, Install from Disk, выбрать этот файл (Blender 4.2 и новее покажет предупреждение про legacy-аддон: это нормально).
  2. Без интерфейса (проверка перед коммитом):
        blender -b <файл>.blend -P tools/blender/ec_road_tools.py -- check [--kind car]
        blender -b <файл>.blend -P tools/blender/ec_road_tools.py -- export --id <id> [--kind car]
     Код возврата 1, если проверка нашла ошибки.
  3. Логику проверки можно прогнать без Blender на готовом снимке сцены: python tools/blender/ec_road_tools_selftest.py

Эталоны и масштаб
  «Эталон» строит в коллекции EC_ref полосу дороги 5 ед., габаритный короб класса машины (легковая, фургон, автобус, грузовик), шасси и колёса по базе.
  Блок «Масштаб» измеряет модель, считает множитель до нужного размера (типовой размер класса, метры натуры или мм модели) и применяет его;
  «Поставить на дорогу» центрирует модель, опускает низ на Z = 0 и поворачивает нос на 90° шагами.

Прицепы и копии
  Классы «Тягач», «Прицеп», «Полуприцеп»: эталон с точками сцепки, проверка coupler и hitch, у прицепа колёса не рулят и не ведут.
  Размеры эталона и диаметр колеса задаются в панели. «Склеить статику», «Чистые копии» и «Детьми body» собирают модель из частей.

Что делает
  Рядом с ec_model_tools.py (вагоны, здания) этот плагин ведёт объекты автодорог. Объект выбирается в панели списком «Объект»; для каждого вида свои
  роли, точки, правила проверки и числа для паспорта. Сейчас реализован один вид: «Машина» (kind = car). Остальные (дорожный знак, сегмент дороги, светофор)
  добавляются новым наследником RoadKind и записью в KINDS, панель и командная строка подхватят их сами.
  Проверка берёт кузов (объект с Custom Property role = body) и всё, что в него вложено, и сверяет с правилами: оси и масштаб, нулевая высота колёс,
  роли и их положение, колёса (радиус, руление, привод), точки датчиков и света, материалы, UV, число треугольников. Отчёт даёт числа для CarConfig.
  Помощники: назначить роль, создать колёса из выделенных мешей (радиус, руль, привод), создать все точки по габариту кузова, применить трансформы.
  Экспорт: glb с нужными настройками (свойства оператора подбираются под версию Blender).
Из Blender ничего не пишется в репозиторий, кроме самого .glb.
"""
bl_info = {
    "name": "EC road tools",
    "author": "ec-project",
    "version": (1, 4, 0),
    "blender": (4, 2, 0),
    "location": "3D Viewport > Sidebar (N) > EC Road",
    "description": "Проверка и экспорт моделей автодорог (машины) для ec-project",
    "category": "Import-Export",
}

import math
import os
import re
import sys

try:
    import bpy
    from bpy.props import BoolProperty, EnumProperty, FloatProperty, IntProperty, PointerProperty, StringProperty
    from mathutils import Matrix, Vector
    HAVE_BPY = True
except ImportError:   # самопроверка без Blender: pure-часть работает на снимках сцены
    bpy = None
    HAVE_BPY = False

# ---------------------------------------------------------------- правила (держать в синхроне с CHEATSHEET_ROAD.md и ATTN_28 D8)
ROLE_RE = re.compile(r"^[a-z][a-z0-9_]*$")
DUP_SUFFIX = re.compile(r"[.]\d{3,}$")
DEFAULT_NAMES = re.compile(r"^(Cube|Plane|Sphere|Cylinder|Cone|Torus|Circle|Empty|Suzanne|Light|Camera|Icosphere|Grid)(\.\d+)?$", re.I)
MAT_PREFIXES = ("paint_", "trim_", "glass_", "emit_", "rubber_", "metal_")
DEFAULT_ART_DIR = r"E:\GodotCopy\Blender\Art"
DEFAULT_MODELS_DIR = r"D:\Godot\ec-project\data\models"
REPORT_TEXT = "EC_road_report"
TOL_Z = 0.1        # допуск высоты низа колёс над Z = 0, ед.
TOL_R = 0.05       # допуск радиуса колеса от габарита меша (доля)
TOL_AXIS = 0.1     # допуск симметрии колёс оси по X и совпадения по Y, ед.

LAST = {"title": "", "text": "", "lines": []}   # lines: [(ERROR|WARN|INFO|SUMMARY, текст)]

REF_COLLECTION = "EC_ref"
REF_PREFIX = "EC_ref_road_"   # только эти объекты пересоздаются: эталоны ec_model_tools не трогаются
UNIT_MM = 10.0                # мм модели H0 в одной единице
H0 = 87.0
LANE_W = 5.0                  # полоса Faller H0 50 мм (ATTN_28 Р12)
MIN_RADIUS = 15.0             # минимальный радиус Faller 150 мм
REF_LEN = 25.0

# ---------------------------------------------------------------- классы машин
# Типовые размеры: натурная техника, делённая на 87, в единицах игры. Диапазоны для проверки (мин, макс).
# chassis: комплект шасси Faller Car System для переделки (ширина и база по каталогу): «Transporter» 21.5 мм, база 28-54 мм;
# «Bus, LKW» 29 мм, база 38-88 мм. Для легковой комплекта в каталоге не взято.
CAR_CLASSES = {
    "car": {"title": "Легковая", "length": 5.2, "width": 2.1, "height": 1.7, "wheelbase": 3.1, "wheel_radius": 0.36,
            "range": {"length": (4.0, 6.0), "width": (1.7, 2.5), "height": (1.4, 2.2), "wheelbase": (2.5, 3.7), "wheel_radius": (0.28, 0.5)},
            "chassis": None},
    "van": {"title": "Фургон, микроавтобус", "length": 6.1, "width": 2.3, "height": 2.5, "wheelbase": 3.9, "wheel_radius": 0.4,
            "range": {"length": (5.0, 8.0), "width": (2.0, 2.9), "height": (2.0, 3.4), "wheelbase": (2.8, 5.4), "wheel_radius": (0.3, 0.55)},
            "chassis": {"width": 2.15, "wheelbase": (2.8, 5.4)}},
    "bus": {"title": "Автобус", "length": 14.0, "width": 2.9, "height": 3.5, "wheelbase": 6.9, "wheel_radius": 0.6,
            "range": {"length": (9.0, 16.0), "width": (2.5, 3.2), "height": (3.2, 4.2), "wheelbase": (3.8, 8.8), "wheel_radius": (0.45, 0.7)},
            "chassis": {"width": 2.9, "wheelbase": (3.8, 8.8)}},
    "truck": {"title": "Грузовик (одиночный)", "length": 11.5, "width": 2.9, "height": 4.4, "wheelbase": 6.0, "wheel_radius": 0.6,
              "range": {"length": (7.0, 14.0), "width": (2.5, 3.2), "height": (3.0, 4.6), "wheelbase": (3.8, 8.8), "wheel_radius": (0.45, 0.75)},
              "chassis": {"width": 2.9, "wheelbase": (3.8, 8.8)}},
    "tractor": {"title": "Седельный тягач", "length": 7.0, "width": 2.9, "height": 4.4, "wheelbase": 4.2, "wheel_radius": 0.6,
                "range": {"length": (5.5, 8.5), "width": (2.5, 3.2), "height": (2.0, 4.6), "wheelbase": (3.5, 5.0), "wheel_radius": (0.45, 0.75)},
                "chassis": {"width": 2.9, "wheelbase": (3.8, 8.8)}},
    # прицепы: база в эталоне не проверяется, оси стоят по axles (доля длины от центра, минус это назад)
    "trailer": {"title": "Прицеп", "length": 8.0, "width": 2.9, "height": 4.0, "wheelbase": 0.0, "wheel_radius": 0.6,
                "range": {"length": (4.0, 11.0), "width": (2.5, 3.2), "height": (1.5, 4.6), "wheel_radius": (0.45, 0.75)},
                "chassis": None, "axles": (-0.2,)},
    "semitrailer": {"title": "Полуприцеп", "length": 14.0, "width": 2.9, "height": 4.5, "wheelbase": 0.0, "wheel_radius": 0.6,
                    "range": {"length": (9.0, 17.0), "width": (2.5, 3.2), "height": (1.5, 4.7), "wheel_radius": (0.45, 0.75)},
                    "chassis": None, "axles": (-0.27, -0.37)},
}
TOWED = ("trailer", "semitrailer")
# Высота сцепки над дорогой: coupler прицепа и hitch тягача должны совпадать, иначе прицеп в игре встанет с наклоном
HITCH_Z = {"truck": 0.8, "trailer": 0.8, "tractor": 1.2, "semitrailer": 1.2}
TOL_HITCH = 0.1
PIN_SET = 1.5       # шкворень полуприцепа от переднего торца назад
DIM_TITLES = {"length": "длина", "width": "ширина", "height": "высота", "wheelbase": "база", "wheel_radius": "радиус колеса"}


# ================================================================ чистая математика масштаба и эталонов
def size_in_units(value, mode):
    """Известный размер в единицах игры. mode: REAL (метры натуры, делятся на 87) или MM (мм модели H0)"""
    if value <= 0:
        raise ValueError("известный размер должен быть больше нуля")
    if mode == "REAL":
        return value * 1000.0 / H0 / UNIT_MM
    if mode == "MM":
        return value / UNIT_MM
    raise ValueError("режим размера: REAL или MM")


def class_target(class_key, source, dims=None):
    """Типовой размер класса для измеряемого источника (LENGTH, WIDTH, HEIGHT, WHEELBASE, WHEEL_D)"""
    c = ref_dims(class_key, dims)
    if source == "WHEEL_D":
        return 2.0 * c["wheel_radius"]
    key = source.lower()
    if key not in ("length", "width", "height", "wheelbase"):
        raise ValueError("для двух вершин типового размера класса нет: задайте метры натуры или мм модели")
    if c[key] <= 0:
        raise ValueError("у этого класса такого размера нет: измеряйте длину, ширину или высоту")
    return c[key]


def scale_factor(measured, target):
    if measured <= 1e-9:
        raise ValueError("измеренный размер равен нулю: нечего масштабировать")
    return target / measured


def check_envelope(class_key, nums):
    """Габарит против полосы и класса: [(уровень, текст)]"""
    out = []
    w, h = nums.get("width", 0.0), nums.get("height", 0.0)
    if w > LANE_W:
        out.append(("ERROR", "Ширина %.2f больше полосы %.1f: нужен масштаб (блок «Масштаб»)" % (w, LANE_W)))
    c = CAR_CLASSES.get(class_key)
    if c is None:
        return out
    for key, (lo, hi) in c["range"].items():
        v = nums.get(key)
        if v is not None and not lo - 1e-6 <= v <= hi + 1e-6:
            out.append(("WARN", "Класс «%s»: %s %.2f вне %.2f..%.2f (типовая %.2f)" % (c["title"], DIM_TITLES[key], v, lo, hi, c[key])))
    ch = c["chassis"]
    if ch and w and w < ch["width"]:
        out.append(("INFO", "Ширина %.2f меньше шасси Faller %.2f: настоящую модель на таком шасси не собрать" % (w, ch["width"])))
    return out


def ref_dims(class_key, dims=None):
    """Размеры эталона: класс с заменой полей из dims (length, width, height, wheelbase, wheel_radius); None и 0 не заменяют"""
    c = dict(CAR_CLASSES[class_key])
    for k, v in (dims or {}).items():
        if v:
            c[k] = v
    return c


def hitch_points(class_key, c):
    """{роль: (x, y, z)} точек сцепки эталона"""
    half = c["length"] * 0.5
    z = HITCH_Z.get(class_key)
    if class_key == "trailer":
        return {"coupler": (0.0, half - 0.2, z)}
    if class_key == "semitrailer":
        return {"coupler": (0.0, half - PIN_SET, z)}
    if class_key == "tractor":
        return {"hitch": (0.0, -c["wheelbase"] * 0.5 + 0.3, z)}
    if class_key == "truck":
        return {"hitch": (0.0, -half - 0.1, z)}
    return {}


def car_refs(class_key, dims=None):
    """Эталон машины: [(имя, форма, центр, размер)]; формы: plane, wire, solid, wheel (ось по X: размер (ширина, радиус, радиус))"""
    c = ref_dims(class_key, dims)
    L, W, H, wb, r = c["length"], c["width"], c["height"], c["wheelbase"], c["wheel_radius"]
    out = [("lane", "plane", (0.0, 0.0, -0.01), (LANE_W, REF_LEN, 0.0)),
           ("guide", "solid", (0.0, 0.0, -0.02), (0.1, REF_LEN, 0.02)),
           ("envelope_%s" % class_key, "wire", (0.0, 0.0, H * 0.5), (W, L, H))]
    ch = c["chassis"]
    ww = 0.4 if r >= 0.5 else 0.25
    cw = ch["width"] if ch else W
    if ch:
        out.append(("chassis", "wire", (0.0, 0.0, r), (cw, wb + 2.0 * r, 0.3)))
    if "axles" in c:
        ys = [("r%d" % i, f * L) for i, f in enumerate(c["axles"], 1)]
    else:
        ys = [("f", wb * 0.5), ("r", -wb * 0.5)]
    for axle, y in ys:
        for side, sx in (("l", -1.0), ("r", 1.0)):
            out.append(("wheel_%s%s" % (axle, side), "wheel", (sx * (cw - ww) * 0.5, y, r), (ww, r, r)))
    for role, pos in hitch_points(class_key, c).items():
        out.append((role, "solid", pos, (0.3, 0.3, 0.15)))
    return out


# ================================================================ роли
class Role:
    """Роль объекта: ключ, подпись, вид (mesh или empty), обязательность, образец имени, подсказка."""

    def __init__(self, key, title, kind, required=False, pattern=None, hint="", group="parts"):
        self.key = key
        self.title = title
        self.kind = kind            # "mesh" | "empty" | "any"
        self.required = required
        self.pattern = re.compile(pattern or "^%s$" % re.escape(key))
        self.hint = hint
        self.group = group          # body | wheel | light | point | mech


class RoadKind:
    """Вид объекта автодорог. Наследник задаёт роли и правила; панель, проверка и экспорт общие."""
    key = ""
    title = ""
    models_subdir = ""             # data/models/<subdir>/<id>/<id>.glb
    tri_budget = 20000
    roles: list = []

    def role_for(self, role):
        for r in self.roles:
            if r.pattern.match(role):
                return r
        return None

    def presets(self):
        """Шаблоны для кнопки «Назначить из шаблона»: [(ключ, подпись, подсказка)]"""
        return [(r.key, r.title, r.hint) for r in self.roles]

    def check(self, snap, opts):
        """Правила вида: (lines, numbers). Переопределяется"""
        return [], {}

    def default_points(self, dims):
        """Точки по габариту кузова для «Создать точки»: {роль: (x, y, z)}. Переопределяется"""
        return {}

    def point_name(self, role):
        return "pt_" + role

    def refs(self, variant, dims=None):
        """Эталон вида: [(имя, форма, центр, размер)]. Переопределяется"""
        return []

    def numbers_text(self, nums):
        return format_numbers(nums)


# ================================================================ Машина
class CarKind(RoadKind):
    key = "car"
    title = "Машина"
    models_subdir = "cars"
    tri_budget = 20000

    # Оси как у вагонов: нос +Y, верх +Z, правый борт по ходу +X (экспортёр превращает +Y в −Z Godot). 1 ед. = 1 см модели H0.
    # Начало координат на уровне дороги (низ колёс Z = 0), в центре кузова по X и Y.
    roles = [
        Role("body", "body: кузов (корень, один меш)", "mesh", True, group="body",
             hint="Корень модели. Все остальные объекты его дети. Начало: Z = 0 на дороге, центр по X и Y"),
        Role("wheel_1", "wheel_<n>: колесо (мешем, origin в центре оси)", "any", True, r"^wheel_[1-9][0-9]*$", group="wheel",
             hint="По одному на колесо, нумерация с 1. Custom Properties: radius (радиус круга катания, ед.), steer (1: рулевое), driven (1: ведущее)"),
        # Свет: роль это пустышка или сам меш плафона. Роли с номером это семейства: каждая семья включается вместе
        Role("headlight_l", "headlight_l: фара левая (ближний)", "any", False, group="light", hint="Ближний свет. Дальний берёт эту же точку, если нет highbeam_*"),
        Role("headlight_r", "headlight_r: фара правая (ближний)", "any", False, group="light"),
        Role("highbeam_l", "highbeam_l: дальний левый (если отдельная лампа)", "any", False, group="light"),
        Role("highbeam_r", "highbeam_r: дальний правый (если отдельная лампа)", "any", False, group="light"),
        Role("taillight_l", "taillight_l: задний фонарь левый (габарит и стоп)", "any", False, group="light"),
        Role("taillight_r", "taillight_r: задний фонарь правый (габарит и стоп)", "any", False, group="light"),
        Role("brake_1", "brake_<n>: отдельный стоп-сигнал (верхний и т. п.)", "any", False, r"^brake_[1-9][0-9]*$", group="light"),
        Role("reverse_1", "reverse_<n>: фонарь заднего хода (белый)", "any", False, r"^reverse_[1-9][0-9]*$", group="light"),
        Role("turn_fl", "turn_fl: поворотник передний левый", "any", False, group="light"),
        Role("turn_fr", "turn_fr: поворотник передний правый", "any", False, group="light"),
        Role("turn_rl", "turn_rl: поворотник задний левый", "any", False, group="light"),
        Role("turn_rr", "turn_rr: поворотник задний правый", "any", False, group="light"),
        Role("marker_f_1", "marker_f_<n>: габарит передний (белый)", "any", False, r"^marker_f_[1-9][0-9]*$", group="light"),
        Role("marker_r_1", "marker_r_<n>: габарит задний (красный)", "any", False, r"^marker_r_[1-9][0-9]*$", group="light"),
        Role("marker_s_1", "marker_s_<n>: габарит боковой (оранжевый)", "any", False, r"^marker_s_[1-9][0-9]*$", group="light"),
        Role("fog_f_1", "fog_f_<n>: противотуманка передняя", "any", False, r"^fog_f_[1-9][0-9]*$", group="light"),
        Role("fog_r_1", "fog_r_<n>: противотуманный фонарь задний", "any", False, r"^fog_r_[1-9][0-9]*$", group="light"),
        Role("beacon_1", "beacon_<n>: проблесковый маяк", "any", False, r"^beacon_[1-9][0-9]*$", group="light", hint="Фазу мигания задаёт номер: чётные и нечётные по очереди"),
        Role("work_1", "work_<n>: рабочий белый плафон на борту", "any", False, r"^work_[1-9][0-9]*$", group="light"),
        Role("interior_1", "interior_<n>: свет салона или кабины", "any", False, r"^interior_[1-9][0-9]*$", group="light"),
        Role("hitch", "hitch: крюк или седло тягача", "any", False, group="body", hint="Сюда цепляется прицеп"),
        Role("coupler", "coupler: петля дышла или шкворень прицепа", "any", False, group="body", hint="Точка прицепа, которая садится на hitch тягача"),
        Role("cargo_bed", "cargo_bed: пол открытого кузова", "mesh", False, group="body", hint="Меш пола кузова: по нему игра кладёт груз"),
        Role("power_switch", "power_switch: выключатель на крыше", "any", False, group="light", hint="Клик по нему у выделенной машины включает и выключает её"),
        Role("mirror_l", "mirror_l: зеркало левое (не входит в ширину)", "mesh", False, group="mirror", hint="Зеркала не считаются в ширине кузова"),
        Role("mirror_r", "mirror_r: зеркало правое (не входит в ширину)", "mesh", False, group="mirror"),
        Role("bumper_f", "bumper_f: передняя точка кузова (бампер)", "empty", False, group="point",
             hint="Определяет переднюю границу для ИК-датчика и габарита. Z на высоте датчика"),
        Role("bumper_r", "bumper_r: задняя точка кузова (бампер)", "empty", False, group="point"),
        Role("guide_point", "guide_point: точка провода (слайдер под передней осью)", "empty", False, group="point",
             hint="На дороге (Z = 0), по центру X, под передней осью: здесь машина «держит» провод; от неё считается руление"),
        Role("ir_rx", "ir_rx: ИК-приёмник дистанции (спереди)", "empty", False, group="point"),
        Role("ir_tx", "ir_tx: ИК-передатчик (сзади)", "empty", False, group="point"),
        Role("hall_sensor", "hall_sensor: датчик Холла (под днищем)", "empty", False, group="point",
             hint="Читает магниты дороги; под днищем, по центру X, ближе к передней оси, Z около 0.1"),
        Role("charger_rx", "charger_rx: приёмник индукционной зарядки (под днищем)", "empty", False, group="point"),
        Role("door_1", "door_<id>: дверь (автобус), подвижная деталь", "mesh", False, r"^door_[a-z0-9_]+$", group="mech",
             hint="Механизм как у вагона: действие mech_<id>, origin на оси петли или направляющей"),
        Role("hatch_1", "hatch_<n>: капот, багажник, люк", "mesh", False, r"^hatch_[a-z0-9_]+$", group="mech"),
    ]

    RECOMMENDED = ["headlight_l", "headlight_r", "taillight_l", "taillight_r", "guide_point"]
    OPTIONAL_INFO = ["bumper_f", "bumper_r", "ir_rx", "ir_tx", "hall_sensor", "charger_rx", "turn_fl", "turn_fr", "turn_rl", "turn_rr"]
    # знак ожидаемой координаты: роль -> (знак X или 0, знак Y или 0)
    SIGNS = {
        "headlight_l": (-1, 1), "headlight_r": (1, 1), "taillight_l": (-1, -1), "taillight_r": (1, -1),
        "turn_fl": (-1, 1), "turn_fr": (1, 1), "turn_rl": (-1, -1), "turn_rr": (1, -1),
        "highbeam_l": (-1, 1), "highbeam_r": (1, 1), "mirror_l": (-1, 0), "mirror_r": (1, 0),
        "bumper_f": (0, 1), "bumper_r": (0, -1), "ir_rx": (0, 1), "ir_tx": (0, -1),
    }

    def check(self, snap, opts):
        return check_car(snap, opts)

    def refs(self, variant, dims=None):
        return car_refs(variant or "car", dims)

    def default_points(self, dims):
        w, ln, h = dims["width"], dims["length"], dims["height"]
        cy = dims["center_y"]
        yf, yr = cy + ln * 0.5, cy - ln * 0.5
        fa = dims.get("front_axle_y", cy + ln * 0.3)
        zl = max(h * 0.30, 0.2)
        variant = dims.get("variant")
        if variant in TOWED:
            yc = yf - (0.2 if variant == "trailer" else PIN_SET)
            return {"coupler": (0.0, yc, HITCH_Z[variant]),
                    "taillight_l": (-w * 0.32, yr, zl), "taillight_r": (w * 0.32, yr, zl),
                    "turn_rl": (-w * 0.42, yr, zl), "turn_rr": (w * 0.42, yr, zl), "reverse_1": (0.0, yr, zl)}
        extra = {}
        if variant == "tractor":
            extra["hitch"] = (0.0, dims.get("rear_axle_y", cy - ln * 0.25) + 0.3, HITCH_Z["tractor"])
        elif variant == "truck":
            extra["hitch"] = (0.0, yr - 0.1, HITCH_Z["truck"])
        return {**extra,
            "headlight_l": (-w * 0.32, yf, zl), "headlight_r": (w * 0.32, yf, zl),
            "taillight_l": (-w * 0.32, yr, zl), "taillight_r": (w * 0.32, yr, zl),
            "turn_fl": (-w * 0.42, yf, zl), "turn_fr": (w * 0.42, yf, zl),
            "turn_rl": (-w * 0.42, yr, zl), "turn_rr": (w * 0.42, yr, zl),
            "bumper_f": (0.0, yf, zl), "bumper_r": (0.0, yr, zl),
            "guide_point": (0.0, fa, 0.0),
            "ir_rx": (0.0, yf, zl * 1.2), "ir_tx": (0.0, yr, zl * 1.2),
            "hall_sensor": (0.0, fa - ln * 0.05, 0.1), "charger_rx": (0.0, cy, 0.1),
        }


# ================================================================ Индикатор навеса (F2)
# Модель для RoadDeviceConfig.visual.scene (RoadIndicatorFactory). Лицо в −Y Blender (это +Z Godot, к полотну), основание на Z = 0.
# Лампы: меши с именем на «Lamp» (первая главная), игра сама ставит им материал. Центр клика: пустышка с именем «Click» (прямой ребёнок кузова).
# height: (мин, макс) полной высоты; click: высота клика у примитива (None: нажать нельзя); lamps: (x, z) ламп примитива
INDICATOR_STYLES = {
    "signal": {"title": "Микросветофор (стоп)", "height": (4.0, 5.2), "lamps": ((0.0, 4.5), (0.0, 4.0)), "click": 4.25, "front": True,
               "boxes": (("pole", (0.0, 0.0, 1.85), (0.2, 0.2, 3.7)), ("head", (0.0, 0.0, 4.25), (0.5, 0.4, 1.1)))},
    "bus_stop": {"title": "Знак остановки «H»", "height": (1.2, 1.8), "lamps": ((0.0, 0.7),), "click": 1.05, "front": True,
                 "boxes": (("pole", (0.0, 0.0, 0.5), (0.2, 0.2, 1.0)), ("plate", (0.0, 0.0, 1.15), (0.64, 0.05, 0.64)))},
    "parking": {"title": "Знак «P»", "height": (1.2, 1.8), "lamps": ((0.0, 0.62),), "click": 0.95, "front": True,
                "boxes": (("pole", (0.0, 0.0, 0.45), (0.2, 0.2, 0.9)), ("plate", (0.0, 0.0, 1.2), (0.6, 0.05, 0.6)))},
    "sensor": {"title": "Тумба сенсора", "height": (0.4, 1.0), "lamps": ((0.0, 0.66),), "click": None, "front": False,
               "boxes": (("cabinet", (0.0, 0.0, 0.3), (0.8, 0.6, 0.6)),)},
    "direction": {"title": "Указатель перевода", "height": (1.1, 1.6), "lamps": ((-0.22, 1.1), (0.22, 1.1)), "click": 1.1, "front": True,
                  "boxes": (("pole", (0.0, 0.0, 0.45), (0.2, 0.2, 0.9)), ("plate", (0.0, 0.0, 1.1), (0.9, 0.05, 0.45)))},
    "charger": {"title": "Площадка зарядки", "height": (0.1, 0.6), "lamps": ((0.0, 0.3),), "click": 0.3, "front": False,
                "boxes": (("pad", (0.0, 0.0, 0.075), (1.4, 1.4, 0.15)),)},
    "marker": {"title": "Метка магнита", "height": (0.05, 0.45), "lamps": ((0.0, 0.2),), "click": 0.2, "front": False,
               "boxes": (("disc", (0.0, 0.0, 0.05), (0.7, 0.7, 0.1)),)},
}
IND_TRI_BUDGET = 2000


def indicator_refs(style):
    """Эталон индикатора: примитивы игры, лампы и край полотна со стороны лица (−Y)"""
    st = INDICATOR_STYLES[style]
    out = [("road", "plane", (0.0, -1.0 - LANE_W * 0.5, -0.01), (8.0, LANE_W, 0.0))]
    out += [(n, "wire", c, sz) for n, c, sz in st["boxes"]]
    y = -0.2 if st["front"] else 0.0
    for i, (x, z) in enumerate(st["lamps"]):
        out.append(("lamp%d" % i, "wire", (x, y, z), (0.34, 0.34, 0.34)))
    return out


class IndicatorKind(RoadKind):
    key = "indicator"
    title = "Индикатор навеса"
    models_subdir = "indicators"
    tri_budget = IND_TRI_BUDGET
    roles = [Role("body", "body: стойка или корпус (корень)", "mesh", True, group="body",
                  hint="Корень модели, origin (0, 0, 0) у основания. Лампы и Click его дети")]

    def check(self, snap, opts):
        return check_indicator(snap, opts)

    def default_points(self, dims):
        z = INDICATOR_STYLES[dims.get("variant", "signal")]["click"]
        return {} if z is None else {"click": (0.0, 0.0, z)}

    def point_name(self, role):
        return "Click" if role == "click" else "pt_" + role

    def refs(self, variant, dims=None):
        return indicator_refs(variant or "signal")

    def numbers_text(self, nums):
        if "height" not in nums:
            return []
        out = ["Габарит: ширина (X) %.2f, глубина (Y) %.2f, высота (Z) %.2f; ламп %d" % (nums["width"], nums["length"], nums["height"], nums.get("lamps", 0))]
        if "click" in nums:
            x, y, z = nums["click"]
            out.append("Click в Godot: (%.2f, %.2f, %.2f)" % (x, z, -y))
        out.append("RoadDeviceConfig.visual: style = %s, scene = этот .glb, scale = 1" % nums.get("style", ""))
        out.append("Треугольников: %d" % nums.get("triangles", 0))
        return out


KINDS = {"car": CarKind(), "indicator": IndicatorKind()}


def check_indicator(snap, opts):
    L = []
    nums = {}
    by_name = {o["name"]: o for o in snap}
    style = opts.get("variant") or "signal"
    st = INDICATOR_STYLES[style]

    def err(t):
        L.append(("ERROR", t))

    def warn(t):
        L.append(("WARN", t))

    if abs(float(opts.get("unit_scale", 1.0)) - 1.0) > 1e-6:
        err("Unit Scale сцены должен быть 1.0")
    bodies = [o for o in snap if o.get("role") == "body"]
    if len(bodies) != 1:
        err("Нужен ровно один объект с ролью body, найдено %d" % len(bodies))
        return L, nums
    body = bodies[0]
    model = [o for o in snap if o["name"] == body["name"] or _is_descendant(by_name, o, body["name"])]
    if body.get("parent"):
        err("Кузов должен быть корнем (без родителя)")
    if max(abs(c) for c in body["loc"]) > 0.05 or max(abs(c) for c in body["rot"]) > 1e-4 or max(abs(c - 1.0) for c in body["scale"]) > 1e-4:
        err("«%s»: origin должен быть (0, 0, 0), поворот и масштаб применены" % body["name"])
    for o in model:
        if DEFAULT_NAMES.match(o["name"]):
            err("«%s»: имя по умолчанию, назовите осмысленно" % o["name"])
        if DUP_SUFFIX.search(o["name"]):
            warn("«%s»: суффикс .001 в имени" % o["name"])
    meshes = [o for o in model if o["type"] == "MESH"]
    if not meshes:
        err("В модели нет мешей")
        return L, nums
    mn = [min(o["bmin"][i] for o in meshes) for i in range(3)]
    mx = [max(o["bmax"][i] for o in meshes) for i in range(3)]
    nums.update({"width": mx[0] - mn[0], "length": mx[1] - mn[1], "height": mx[2] - mn[2], "style": style, "variant": style})
    if abs(mn[2]) > TOL_Z:
        err("Основание на Z = %.2f, нужно 0" % mn[2])
    lo, hi = st["height"]
    if not lo <= nums["height"] <= hi:
        warn("Высота %.2f вне %.2f..%.2f для «%s»" % (nums["height"], lo, hi, st["title"]))
    if max(nums["width"], nums["length"]) > 2.0:
        warn("Основание %.2f x %.2f больше 2 ед.: заденет полотно" % (nums["width"], nums["length"]))
    if body["name"].startswith("Lamp"):
        err("Корпус нельзя называть на «Lamp»: игра примет его за лампу")
    lamps = sorted((o for o in meshes if o is not body and o["name"].startswith("Lamp")), key=lambda o: o["name"])
    nums["lamps"] = len(lamps)
    need = len(st["lamps"])
    if len(lamps) < need:
        err("Ламп (меши «Lamp…») %d, нужно %d" % (len(lamps), need))
    elif len(lamps) > need:
        warn("Ламп %d, для вида нужно %d: лишние получат цвет первой" % (len(lamps), need))
    centers = [[(o["bmin"][i] + o["bmax"][i]) * 0.5 for i in range(3)] for o in lamps]
    for o, c in zip(lamps, centers):
        d = max(o["bmax"][i] - o["bmin"][i] for i in range(3))
        if not 0.15 <= d <= 0.5:
            warn("«%s»: размер лампы %.2f, по H0 0.3..0.4" % (o["name"], d))
        if st["front"] and c[1] >= 0.0:
            warn("«%s»: лампа не на лицевой стороне (лицо в −Y)" % o["name"])
    if need == 2 and len(lamps) >= 2:
        if style == "signal" and centers[0][2] <= centers[1][2]:
            err("Lamp0 (красная) должна быть выше Lamp1 (зелёная)")
        if style == "direction" and centers[0][0] >= centers[1][0]:
            err("Lamp0 (левая стрелка) должна быть левее Lamp1 (меньший X)")
    click = [o for o in model if o["name"] == "Click"]
    if click:
        nums["click"] = tuple(click[0]["loc"])
        if click[0].get("parent") != body["name"]:
            err("«Click» должен быть прямым ребёнком кузова")
    elif st["click"] is not None:
        warn("Нет пустышки «Click»: клик встанет на высоте 1 ед.")
    nums["triangles"] = sum(int(o.get("tris", 0)) for o in meshes)
    if nums["triangles"] > IND_TRI_BUDGET:
        warn("Треугольников %d, бюджет индикатора %d" % (nums["triangles"], IND_TRI_BUDGET))
    return L, nums


# ================================================================ роли: имя, номер, ожидаемая сторона
NUMBERED_RE = re.compile(r"^(wheel|brake|reverse|marker_[frs]|fog_[fr]|beacon|work|interior)_[1-9][0-9]*$")
MIRROR_ROLES = ("mirror_l", "mirror_r")


def next_roles(template, used, count):
    """count ролей по шаблону. Семейство с номером получает свободные номера, остальные роли повторяются как есть"""
    m = NUMBERED_RE.match(template)
    if not m:
        return [template] * count
    out, n = [], 1
    while len(out) < count:
        r = "%s_%d" % (m.group(1), n)
        if r not in used:
            out.append(r)
        n += 1
    return out


def sign_for(role):
    """(знак X, знак Y) ожидаемого положения роли или None"""
    if role in CarKind.SIGNS:
        return CarKind.SIGNS[role]
    if role.startswith(("marker_f_", "fog_f_")):
        return (0, 1)
    if role.startswith(("marker_r_", "fog_r_", "brake_", "reverse_")):
        return (0, -1)
    return None


def role_text(kind_key, name, role, data_role=None, props=None):
    """Строка панели «что это за объект»"""
    if not role:
        extra = " (роль «%s» стоит на данных меша, перенесите на объект)" % data_role if data_role else ""
        return "%s: роли нет%s" % (name, extra)
    r = KINDS[kind_key].role_for(role)
    title = r.title.split(": ", 1)[-1] if r else "неизвестная роль"
    out = "%s: %s (%s)" % (name, role, title)
    if role.startswith("wheel_") and props:
        out += "; " + ", ".join("%s %s" % (k, props[k]) for k in ("radius", "steer", "driven") if k in props)
    return out


def check_markup(kind, model, mn, mx):
    """Частые ошибки разметки: роль не та, что в имени объекта; точка вне модели; одна роль у двух объектов"""
    out, seen = [], {}
    for o in model:
        role = o.get("role")
        if not role:
            continue
        seen.setdefault(role, []).append(o["name"])
        base = DUP_SUFFIX.sub("", o["name"])
        if base != role and base != "body" and kind.role_for(base) is not None:
            out.append(("WARN", "«%s»: имя это роль, а роль стоит «%s»" % (o["name"], role)))
        if o["type"] == "EMPTY" and any(not mn[i] - 0.5 <= o["loc"][i] <= mx[i] + 0.5 for i in range(3)):
            out.append(("WARN", "«%s» (%s): точка вне габарита модели" % (o["name"], role)))
    for role, names in seen.items():
        if len(names) > 1 and not role.startswith("wheel_"):
            out.append(("WARN", "Роль «%s» сразу у: %s" % (role, ", ".join(names))))
    return out


# ================================================================ чистая проверка по снимку сцены
# Снимок: список словарей-объектов
#   {name, type ("MESH"|"EMPTY"|"OTHER"), role, parent (имя или None), loc (мировая позиция), rot (локальный Euler, рад), scale (локальный),
#    bmin, bmax (мировой габарит меша; у пустышки равны loc), tris, mats [имена материалов], uv (число карт), props {radius, steer, driven}, actions [имена]}
# opts: {"unit_scale": 1.0, "variant": класс машины или вид индикатора, можно не задавать}

def _role_objs(snap, rx):
    return [o for o in snap if o.get("role") and rx.match(o["role"])]


def _is_descendant(snap_by_name, obj, ancestor_name):
    p = obj.get("parent")
    seen = 0
    while p is not None and seen < 64:
        if p == ancestor_name:
            return True
        po = snap_by_name.get(p)
        p = po.get("parent") if po else None
        seen += 1
    return False


def check_car(snap, opts):
    L = []   # (уровень, текст)
    nums = {}
    by_name = {o["name"]: o for o in snap}
    kind = KINDS["car"]

    def err(t):
        L.append(("ERROR", t))

    def warn(t):
        L.append(("WARN", t))

    def info(t):
        L.append(("INFO", t))

    if abs(float(opts.get("unit_scale", 1.0)) - 1.0) > 1e-6:
        err("Unit Scale сцены %.4f, нужно 1.0 (Scene Properties, Units). 1 единица = 1 см модели" % float(opts.get("unit_scale", 1.0)))

    bodies = [o for o in snap if o.get("role") == "body"]
    if len(bodies) != 1:
        err("Нужен ровно один объект с ролью body, найдено %d" % len(bodies))
        return L, nums
    body = bodies[0]
    model = [o for o in snap if o["name"] == body["name"] or _is_descendant(by_name, o, body["name"])]

    # --- имена и роли
    for o in model:
        n = o["name"]
        if DEFAULT_NAMES.match(n):
            err("«%s»: имя по умолчанию, назовите осмысленно" % n)
        if DUP_SUFFIX.search(n):
            warn("«%s»: суффикс .001 в имени (дубликат)" % n)
        r = o.get("role")
        if r:
            if not ROLE_RE.match(r):
                err("«%s»: роль «%s» не по правилам (строчные латинские буквы, цифры, _)" % (n, r))
            elif kind.role_for(r) is None:
                warn("«%s»: роль «%s» неизвестна плагину (игра её не знает)" % (n, r))
    for o in snap:
        if o not in model and o.get("role"):
            warn("«%s»: роль «%s», но объект не вложен в кузов, в экспорт он не попадёт вместе с моделью" % (o["name"], o["role"]))

    # --- трансформы
    if max(abs(c) for c in body["rot"]) > 1e-4 or max(abs(c - 1.0) for c in body["scale"]) > 1e-4:
        err("Кузов «%s»: поворот или масштаб не применены (Ctrl+A, Rotation и Scale)" % body["name"])
    if max(abs(c) for c in body["loc"][:2]) > 0.3 or abs(body["loc"][2]) > TOL_Z:
        err("Кузов «%s»: origin в (%.2f, %.2f, %.2f), нужен (0, 0, 0): центр по X и Y, Z = 0 на дороге" % (body["name"], *body["loc"]))
    for o in model:
        if o is body:
            continue
        if o["type"] == "MESH" and (max(abs(c) for c in o["rot"]) > 1e-4 or max(abs(c - 1.0) for c in o["scale"]) > 1e-4):
            warn("«%s»: поворот или масштаб не применены (применять только Rotation и Scale, Location не трогать)" % o["name"])

    # --- габарит и оси
    meshes = [o for o in model if o["type"] == "MESH"]
    if not meshes:
        err("В модели нет мешей")
        return L, nums
    mirrors = [o for o in model if o.get("role") in MIRROR_ROLES]
    hull = [o for o in meshes if o not in mirrors and not any(_is_descendant(by_name, o, mr["name"]) for mr in mirrors)]
    if not hull:
        err("Кроме зеркал мешей нет")
        return L, nums
    if mirrors:
        span = max(o["bmax"][0] for o in meshes) - min(o["bmin"][0] for o in meshes)
        info("Ширина с зеркалами %.2f; в паспорт и проверку идёт ширина кузова" % span)
    mn = [min(o["bmin"][i] for o in hull) for i in range(3)]
    mx = [max(o["bmax"][i] for o in hull) for i in range(3)]
    length, width, height = mx[1] - mn[1], mx[0] - mn[0], mx[2] - mn[2]
    cx, cy = (mx[0] + mn[0]) * 0.5, (mx[1] + mn[1]) * 0.5
    variant = opts.get("variant")
    towed = variant in TOWED
    nums.update({"length": length, "width": width, "height": height, "center_x": cx, "center_y": cy, "min_z": mn[2], "variant": variant})
    if abs(mn[2]) > TOL_Z:
        err("Низ модели на Z = %.2f, колёса должны стоять на дороге: низ на Z = 0 (допуск %.1f)" % (mn[2], TOL_Z))
    if abs(cx) > 0.3:
        warn("Центр габарита по X = %.2f, кузов смещён от оси (допуск 0.3)" % cx)
    if abs(cy) > max(0.1 * length, 0.3):
        warn("Центр габарита по Y = %.2f: начало координат должно быть в центре длины кузова" % cy)
    if length < width * 0.9:
        warn("Длина (по Y) %.2f меньше ширины (по X) %.2f: нос должен смотреть в +Y" % (length, width))

    # --- колёса
    wheels = _role_objs(model, re.compile(r"^wheel_[1-9][0-9]*$"))
    need = 2 if towed else 4
    if len(wheels) < need:
        err("Колёс (роль wheel_<n>) %d, нужно не меньше %d" % (len(wheels), need))
    seen_roles = set()
    for w in wheels:
        if w["role"] in seen_roles:
            err("Роль %s стоит на двух объектах" % w["role"])
        seen_roles.add(w["role"])
        props = w.get("props", {})
        if "radius" not in props:
            err("«%s»: нет Custom Property radius (радиус круга катания; кнопка «Колёса из выделенных» ставит его сама)" % w["name"])
            continue
        r = float(props["radius"])
        if not 0.2 <= r <= 3.0:
            warn("«%s»: radius %.2f вне 0.2..3 (единица 1 см модели)" % (w["name"], r))
        if w["type"] == "MESH":
            rz = (w["bmax"][2] - w["bmin"][2]) * 0.5
            if abs(rz - r) > max(TOL_R * r, 0.03):
                warn("«%s»: radius %.2f, а по габариту меша по высоте %.2f" % (w["name"], r, rz))
        if abs(w["loc"][2] - r) > max(TOL_Z, TOL_R * r):
            err("«%s»: ось колеса на высоте %.2f, нужна radius = %.2f (origin в центре оси, низ колеса на дороге)" % (w["name"], w["loc"][2], r))
        for k in ("steer", "driven"):
            if k in props and int(props[k]) not in (0, 1):
                warn("«%s»: %s должно быть 0 или 1" % (w["name"], k))
    # оси: колёса с одним Y
    axles = {}
    for w in wheels:
        axles.setdefault(round(w["loc"][1] / TOL_AXIS), []).append(w)
    if wheels:
        info("Осей: %d" % len(axles))
    for k, ws in sorted(axles.items()):
        if len(ws) == 2:
            if abs(ws[0]["loc"][0] + ws[1]["loc"][0]) > TOL_AXIS or ws[0]["loc"][0] * ws[1]["loc"][0] > 0:
                warn("Ось на Y = %.2f: колёса не симметричны по X" % ws[0]["loc"][1])
            if abs(float(ws[0].get("props", {}).get("radius", 0)) - float(ws[1].get("props", {}).get("radius", 0))) > 0.02:
                warn("Ось на Y = %.2f: у колёс разный radius" % ws[0]["loc"][1])
        elif len(ws) != 1:
            warn("Ось на Y = %.2f: %d колёс (ожидалось 2)" % (ws[0]["loc"][1], len(ws)))
    if towed:
        for w in wheels:
            if int(w.get("props", {}).get("steer", 0)) == 1 or int(w.get("props", {}).get("driven", 0)) == 1:
                warn("«%s»: у прицепа колёса не рулевые и не ведущие (steer = 0, driven = 0)" % w["name"])
    if wheels and not towed and not any(int(w.get("props", {}).get("steer", 0)) == 1 for w in wheels):
        warn("Ни одно колесо не рулевое (steer = 1): передние колёса не будут поворачиваться по кривизне провода")
    if wheels and not towed and not any(int(w.get("props", {}).get("driven", 0)) == 1 for w in wheels):
        warn("Ни одно колесо не ведущее (driven = 1): вращение колёс считается по мотору, ведущие нужны для буксования")
    if wheels:
        rs = [float(w.get("props", {}).get("radius", 0)) for w in wheels if "radius" in w.get("props", {})]
        ys = sorted({round(w["loc"][1], 2) for w in wheels})
        if rs:
            nums["wheel_radius"] = sum(rs) / len(rs)
        if ys:
            nums["rear_axle_y"] = ys[0]
        if len(ys) >= 2 and not towed:
            nums["wheelbase"] = ys[-1] - ys[0]
            nums["front_axle_y"] = ys[-1]
        wx = [abs(w["loc"][0]) for w in wheels]
        if wx:
            nums["track"] = 2.0 * (sum(wx) / len(wx))
    for w in wheels:
        if not _is_descendant(by_name, w, body["name"]):
            err("«%s»: колесо не вложено в кузов (Ctrl+P, Object (Keep Transform))" % w["name"])

    # --- свет и точки
    recommended = ["taillight_l", "taillight_r", "coupler"] if towed else kind.RECOMMENDED + (["hitch"] if variant == "tractor" else [])
    optional = ["turn_rl", "turn_rr"] if towed else kind.OPTIONAL_INFO
    for o in model:
        r = o.get("role") or ""
        if towed and r.startswith(("headlight_", "highbeam_", "turn_f", "fog_f_", "guide_point", "ir_rx", "hitch")):
            warn("«%s» (%s): у прицепа такой роли не бывает" % (o["name"], r))
        if (towed and r == "coupler") or (variant in ("truck", "tractor") and r == "hitch"):
            z = (o["bmin"][2] + o["bmax"][2]) * 0.5
            if abs(z - HITCH_Z[variant]) > TOL_HITCH:
                warn("«%s» (%s): высота %.2f, для класса нужна %.1f, иначе прицеп в игре встанет с наклоном" % (o["name"], r, z, HITCH_Z[variant]))
            y = (o["bmin"][1] + o["bmax"][1]) * 0.5
            if towed and y <= cy:
                warn("«%s» (coupler): сцепка должна быть впереди (+Y)" % o["name"])
    if towed:
        info("Паспорт прицепа: компонент TrailerSetting вместо RoadVehicleSettings, флаг trailer (образец trailer_flatbed.tres)")
    for key in recommended:
        if not any(o.get("role") == key for o in model):
            warn("Нет роли %s (рекомендуется): в игре будет позиция по умолчанию" % key)
    for key in optional:
        if not any(o.get("role") == key for o in model):
            info("Нет точки %s: в игре позиция по умолчанию" % key)
    for o in model:
        sg = sign_for(o.get("role") or "")
        if sg:
            sx, sy = sg
            pos = [(o["bmin"][i] + o["bmax"][i]) * 0.5 for i in range(3)]   # у меша origin может быть не на плафоне
            if sx and pos[0] * sx < -0.05:
                warn("«%s» (%s): по X %.2f, ожидалась %s сторона (правый борт по ходу это +X)" % (o["name"], o["role"], pos[0], "правая" if sx > 0 else "левая"))
            if sy and pos[1] * sy < -0.05:
                warn("«%s» (%s): по Y %.2f, ожидался %s конец (нос это +Y)" % (o["name"], o["role"], pos[1], "передний" if sy > 0 else "задний"))
        if o.get("role") == "guide_point" and (abs(o["loc"][2]) > TOL_Z or abs(o["loc"][0]) > 0.2):
            warn("«%s» (guide_point): положение (%.2f, %.2f, %.2f), нужна дорога по центру: X = 0, Z = 0" % (o["name"], *o["loc"]))
        if o.get("role") == "hall_sensor" and o["loc"][2] > 0.5:
            warn("«%s» (hall_sensor): высота %.2f, датчик Холла стоит под днищем (Z около 0.1)" % (o["name"], o["loc"][2]))
        r = o.get("role")
        if r:
            rr = kind.role_for(r)
            if rr is not None and rr.kind == "empty" and o["type"] != "EMPTY":
                warn("«%s» (%s): роль ждёт пустышку (Empty), а объект %s" % (o["name"], r, o["type"]))
            if rr is not None and rr.kind == "mesh" and o["type"] != "MESH":
                warn("«%s» (%s): роль ждёт меш, а объект %s" % (o["name"], r, o["type"]))

    # --- материалы, UV, треугольники
    mats = set()
    tris = 0
    for o in meshes:
        tris += int(o.get("tris", 0))
        for m in o.get("mats", []):
            mats.add(m)
        if int(o.get("uv", 0)) == 0:
            warn("«%s»: нет UV (текстуры и кисть не лягут)" % o["name"])
    for m in sorted(mats):
        if DUP_SUFFIX.search(m):
            warn("Материал «%s»: суффикс .001" % m)
        if not m.startswith(MAT_PREFIXES):
            warn("Материал «%s»: префикс не из %s" % (m, ", ".join(MAT_PREFIXES)))
    if mats and not any(m.startswith("paint_") for m in mats):
        warn("Нет материалов paint_*: кузов нельзя перекрасить в игре")
    nums["triangles"] = tris
    L.extend(check_envelope(opts.get("variant"), nums))
    L.extend(check_markup(kind, model, mn, mx))
    c = CAR_CLASSES.get(opts.get("variant"))
    if c and not mirrors and width > c["range"]["width"][1]:
        info("Если ширину дают зеркала, назначьте им роли mirror_l и mirror_r")
    if tris > 2 * kind.tri_budget:
        err("Треугольников %d, бюджет машины %d (ошибка выше двойного)" % (tris, kind.tri_budget))
    elif tris > kind.tri_budget:
        warn("Треугольников %d, бюджет машины %d" % (tris, kind.tri_budget))
    # --- механизмы
    for o in model:
        for a in o.get("actions", []):
            if not a.startswith("mech_"):
                warn("«%s»: действие «%s» не называется mech_<id>, игра его не увидит" % (o["name"], a))
    return L, nums


def format_numbers(nums):
    """Числа для CarConfig и подсказка по единицам"""
    if not nums:
        return []
    out = []
    if "length" in nums:
        out.append("Габарит: длина (Y) %.2f, ширина (X) %.2f, высота (Z) %.2f" % (nums["length"], nums["width"], nums["height"]))
    if "length" in nums:
        out.append("Обёртка .tscn: BoxShape3D size = Vector3(%.2f, %.2f, %.2f), центр на высоте %.2f" % (
            nums["width"], nums["height"], nums["length"], nums["height"] * 0.5))
    if "wheelbase" in nums:
        out.append("База (между крайними осями) %.2f, колея %.2f" % (nums["wheelbase"], nums.get("track", 0.0)))
    out.append("Треугольников: %d" % nums.get("triangles", 0))
    return out


def run_check(kind_key, snap, opts):
    """Проверка вида: [(уровень, текст)] с итоговой строкой и числами"""
    kind = KINDS[kind_key]
    lines, nums = kind.check(snap, opts)
    errs = sum(1 for lv, _ in lines if lv == "ERROR")
    warns = sum(1 for lv, _ in lines if lv == "WARN")
    for t in kind.numbers_text(nums):
        lines.append(("INFO", t))
    lines.append(("SUMMARY", "Ошибок %d, предупреждений %d" % (errs, warns)))
    return lines, nums, errs


def lines_to_text(title, lines, show_info=True):
    out = [title]
    for lv, t in lines:
        if lv == "INFO" and not show_info:
            continue
        out.append("[%s] %s" % (lv, t) if lv != "SUMMARY" else t)
    return "\n".join(out)


# ================================================================ слой Blender
if HAVE_BPY:
    def settings(scene=None):
        return (scene or bpy.context.scene).ec_road

    def _role(obj):
        r = obj.get("role")
        return r if isinstance(r, str) else None

    def _bbox(obj):
        pts = [obj.matrix_world @ Vector(c) for c in obj.bound_box]
        return ([min(p[i] for p in pts) for i in range(3)], [max(p[i] for p in pts) for i in range(3)])

    def snapshot_scene(scene=None):
        scene = scene or bpy.context.scene
        out = []
        for o in scene.objects:
            if o.type not in ("MESH", "EMPTY"):
                continue
            wl = o.matrix_world.translation
            d = {
                "name": o.name, "type": o.type, "role": _role(o), "parent": o.parent.name if o.parent else None,
                "loc": (wl.x, wl.y, wl.z), "rot": tuple(o.rotation_euler), "scale": tuple(o.scale),
                "props": {k: o[k] for k in ("radius", "steer", "driven") if k in o.keys()},
                "actions": [],
            }
            ad = o.animation_data
            if ad and ad.action:
                d["actions"].append(ad.action.name)
            if o.type == "MESH":
                bmn, bmx = _bbox(o)
                me = o.data
                d.update({"bmin": tuple(bmn), "bmax": tuple(bmx), "tris": sum(max(len(p.vertices) - 2, 0) for p in me.polygons),
                          "mats": [s.material.name for s in o.material_slots if s.material], "uv": len(me.uv_layers)})
            else:
                d.update({"bmin": (wl.x, wl.y, wl.z), "bmax": (wl.x, wl.y, wl.z), "tris": 0, "mats": [], "uv": 0})
            out.append(d)
        return out

    def _show(title, lines):
        text = lines_to_text(title, lines, settings().show_info)
        LAST["title"], LAST["text"], LAST["lines"] = title, text, lines
        tb = bpy.data.texts.get(REPORT_TEXT) or bpy.data.texts.new(REPORT_TEXT)
        tb.clear()
        tb.write(text)
        try:
            bpy.context.window_manager.clipboard = text
        except Exception:
            pass
        print(text)

    def _opts(scene):
        s = settings(scene)
        return {"unit_scale": scene.unit_settings.scale_length, "variant": s.car_class if s.kind == "car" else s.ind_style}

    def _ref_size(s):
        return {"length": s.ref_length, "width": s.ref_width, "height": s.ref_height, "wheelbase": s.ref_wheelbase,
                "wheel_radius": s.ref_wheel_d * 0.5}

    def _fill_ref(self, context=None):
        c = CAR_CLASSES[self.car_class]
        self.ref_length, self.ref_width, self.ref_height = c["length"], c["width"], c["height"]
        self.ref_wheelbase, self.ref_wheel_d = c["wheelbase"], 2.0 * c["wheel_radius"]

    def do_check(scene=None):
        scene = scene or bpy.context.scene
        kind_key = settings(scene).kind
        snap = snapshot_scene(scene)
        lines, nums, errs = run_check(kind_key, snap, _opts(scene))
        _show("Проверка: %s" % KINDS[kind_key].title, lines)
        return errs, nums

    # ---------------------------------------------------------------- помощники
    def _body(scene):
        b = [o for o in scene.objects if _role(o) == "body"]
        return b[0] if len(b) == 1 else None

    def _selected_meshes(context):
        return [o for o in context.selected_objects if o.type == "MESH"]

    def _set_origin_to_bounds_center(o):
        bmn, bmx = _bbox(o)
        cw = Vector([(bmn[i] + bmx[i]) * 0.5 for i in range(3)])
        mw = o.matrix_world.copy()
        off_local = mw.inverted() @ cw
        o.data.transform(Matrix.Translation(-off_local))
        o.matrix_world = mw @ Matrix.Translation(off_local)

    def _parent_keep(child, parent):
        mw = child.matrix_world.copy()
        child.parent = parent
        child.matrix_parent_inverse = parent.matrix_world.inverted()
        child.matrix_world = mw

    class EC_OT_road_assign_role(bpy.types.Operator):
        bl_idname = "ec_road.assign_role"
        bl_label = "Назначить роль выделенным"
        bl_options = {"REGISTER", "UNDO"}
        custom: BoolProperty(default=False)

        def execute(self, context):
            s = settings()
            role = s.custom_role.strip() if self.custom else s.role_template
            if not role or not ROLE_RE.match(role):
                self.report({"ERROR"}, "Роль «%s» не по правилам: строчные латинские буквы, цифры, _" % role)
                return {"CANCELLED"}
            sel = sorted(context.selected_objects, key=lambda o: (-round(o.matrix_world.translation.y, 1), o.matrix_world.translation.x, o.name))
            if not sel:
                self.report({"ERROR"}, "Ничего не выделено")
                return {"CANCELLED"}
            used = {_role(o) for o in context.scene.objects if o not in sel}
            roles = [role] * len(sel) if self.custom else next_roles(role, used, len(sel))
            for o, r in zip(sel, roles):
                o["role"] = r
            self.report({"INFO"}, "Роли: %s" % ", ".join(sorted(set(roles))))
            return {"FINISHED"}

    class EC_OT_road_clear_role(bpy.types.Operator):
        bl_idname = "ec_road.clear_role"
        bl_label = "Удалить роль у выделенных"
        bl_options = {"REGISTER", "UNDO"}

        def execute(self, context):
            for o in context.selected_objects:
                for holder in (o, getattr(o, "data", None)):
                    if holder is not None and "role" in holder.keys():
                        del holder["role"]
            return {"FINISHED"}

    class EC_OT_road_apply(bpy.types.Operator):
        bl_idname = "ec_road.apply_transforms"
        bl_label = "Применить трансформы"
        bl_description = "Кузов целиком (Location, Rotation, Scale), детали только Rotation и Scale (Location сбросил бы origin шарнира)"
        bl_options = {"REGISTER", "UNDO"}

        def execute(self, context):
            scene = context.scene
            body = _body(scene)
            if body is None:
                self.report({"ERROR"}, "Нужен один объект с ролью body")
                return {"CANCELLED"}
            parts = [o for o in scene.objects if o.type == "MESH" and o is not body and o.parent is body]
            for o in [body] + parts:
                for x in context.view_layer.objects:
                    x.select_set(False)
                o.select_set(True)
                context.view_layer.objects.active = o
                try:
                    bpy.ops.object.transform_apply(location=(o is body), rotation=True, scale=True)
                except RuntimeError as e:
                    self.report({"WARNING"}, "«%s»: %s" % (o.name, e))
            return {"FINISHED"}

    class EC_OT_road_wheels(bpy.types.Operator):
        bl_idname = "ec_road.make_wheels"
        bl_label = "Колёса из выделенных"
        bl_description = ("Выделенные меши колёс: origin в центр габарита, дети кузова, роли wheel_1.. (сначала передняя ось, слева направо), "
                          "radius по высоте габарита, steer и driven по настройкам")
        bl_options = {"REGISTER", "UNDO"}

        def execute(self, context):
            s = settings()
            scene = context.scene
            body = _body(scene)
            sel = [o for o in _selected_meshes(context) if o is not _body(scene)]
            if body is None or not sel:
                self.report({"ERROR"}, "Нужны кузов с ролью body и выделенные меши колёс")
                return {"CANCELLED"}
            for o in sel:
                _set_origin_to_bounds_center(o)
                _parent_keep(o, body)
            # сначала передняя ось (больший Y), внутри оси слева направо
            order = sorted(sel, key=lambda o: (-round(o.matrix_world.translation.y / TOL_AXIS), o.matrix_world.translation.x))
            ys = sorted({round(o.matrix_world.translation.y / TOL_AXIS) for o in sel}, reverse=True)
            for i, o in enumerate(order, 1):
                bmn, bmx = _bbox(o)
                o["role"] = "wheel_%d" % i
                o["radius"] = round((bmx[2] - bmn[2]) * 0.5, 3)
                ax = ys.index(round(o.matrix_world.translation.y / TOL_AXIS))
                front = ax == 0
                rear = ax == len(ys) - 1
                towed = s.car_class in TOWED
                o["steer"] = 1 if (front and s.steer_front and not towed) else 0
                o["driven"] = 0 if towed else 1 if (s.drive == "ALL" or (s.drive == "FRONT" and front) or (s.drive == "REAR" and rear)) else 0
            self.report({"INFO"}, "Колёс: %d, осей: %d" % (len(order), len(ys)))
            return {"FINISHED"}

    class EC_OT_road_points(bpy.types.Operator):
        bl_idname = "ec_road.make_points"
        bl_label = "Создать точки и свет"
        bl_description = "Пустышки всех недостающих точек и источников света по габариту кузова. Положение потом правится руками (G)"
        bl_options = {"REGISTER", "UNDO"}

        def execute(self, context):
            scene = context.scene
            body = _body(scene)
            if body is None:
                self.report({"ERROR"}, "Нужен один объект с ролью body")
                return {"CANCELLED"}
            kind = KINDS[settings().kind]
            snap = snapshot_scene(scene)
            _, nums = kind.check(snap, _opts(scene))
            if "length" not in nums:
                self.report({"ERROR"}, "Не удалось определить габарит")
                return {"CANCELLED"}
            have = {_role(o) for o in scene.objects}
            made = 0
            for role, pos in kind.default_points(nums).items():
                if role in have:
                    continue
                name = kind.point_name(role)
                if name in scene.objects:
                    continue
                e = bpy.data.objects.new(name, None)
                e.empty_display_type = "ARROWS" if role.startswith(("headlight", "taillight", "turn")) else "PLAIN_AXES"
                e.empty_display_size = 0.4
                context.collection.objects.link(e)
                e.matrix_world = Matrix.Translation(Vector(pos))
                _parent_keep(e, body)
                e["role"] = role
                made += 1
            self.report({"INFO"}, "Создано точек: %d" % made)
            return {"FINISHED"}

    def _ref_mesh(name, shape, size):
        sx, sy, sz = size[0] * 0.5, size[1] * 0.5, size[2] * 0.5
        me = bpy.data.meshes.new(name)
        if shape == "plane":
            me.from_pydata([(-sx, -sy, 0), (sx, -sy, 0), (sx, sy, 0), (-sx, sy, 0)], [], [(0, 1, 2, 3)])
        elif shape == "wheel":   # цилиндр с осью по X: size = (ширина, радиус, радиус)
            n, r = 20, size[1]
            v = [(x, r * math.cos(math.tau * i / n), r * math.sin(math.tau * i / n)) for x in (-sx, sx) for i in range(n)]
            f = [(i, (i + 1) % n, (i + 1) % n + n, i + n) for i in range(n)]
            me.from_pydata(v, [], f + [tuple(range(n - 1, -1, -1)), tuple(range(n, 2 * n))])
        else:
            v = [(x, y, z) for x in (-sx, sx) for y in (-sy, sy) for z in (-sz, sz)]
            me.from_pydata(v, [], [(0, 1, 3, 2), (4, 6, 7, 5), (0, 4, 5, 1), (2, 3, 7, 6), (0, 2, 6, 4), (1, 5, 7, 3)])
        me.update()
        return me

    def clear_refs():
        for o in list(bpy.data.objects):
            if o.name.startswith(REF_PREFIX):
                me = o.data
                bpy.data.objects.remove(o, do_unlink=True)
                if me is not None and me.users == 0:
                    bpy.data.meshes.remove(me)

    def make_refs(scene):
        s = settings(scene)
        clear_refs()
        col = bpy.data.collections.get(REF_COLLECTION) or bpy.data.collections.new(REF_COLLECTION)
        if col.name not in scene.collection.children:
            scene.collection.children.link(col)
        refs = KINDS[s.kind].refs(_opts(scene)["variant"], _ref_size(s))
        for name, shape, center, size in refs:
            ob = bpy.data.objects.new(REF_PREFIX + name, _ref_mesh(REF_PREFIX + name, shape, size))
            ob.location = center
            col.objects.link(ob)
            ob.display_type = "WIRE" if shape == "wire" else "SOLID"
            ob.color = (0.15, 0.6, 1.0, 0.35)
            ob.hide_select = True
            ob.hide_render = True
        return len(refs)

    class EC_OT_road_refs(bpy.types.Operator):
        bl_idname = "ec_road.refs"
        bl_label = "Эталон"
        bl_description = "Коллекция EC_ref: полоса, габарит, шасси и колёса класса (или примитивы индикатора). Мышью не выбирается, в экспорт не входит"
        bl_options = {"REGISTER", "UNDO"}

        def execute(self, context):
            self.report({"INFO"}, "Эталонных объектов: %d" % make_refs(context.scene))
            return {"FINISHED"}

    class EC_OT_road_refs_clear(bpy.types.Operator):
        bl_idname = "ec_road.refs_clear"
        bl_label = "Убрать эталон"
        bl_options = {"REGISTER", "UNDO"}

        def execute(self, context):
            clear_refs()
            return {"FINISHED"}

    # ---------------------------------------------------------------- масштаб и постановка
    def _model(scene):
        body = _body(scene)
        return (body, [body] + list(body.children_recursive)) if body else (None, [])

    def _fcurves(act):
        fcs = list(getattr(act, "fcurves", None) or [])
        if not fcs:   # слоистые действия Blender 4.4 и новее
            for layer in getattr(act, "layers", []):
                for strip in layer.strips:
                    for bag in getattr(strip, "channelbags", []):
                        fcs += list(bag.fcurves)
        return fcs

    def scale_model(scene, f):
        """Кузов и все части в f раз вокруг начала мира: меши, положения, ключи положения, radius колёс"""
        _, objs = _model(scene)
        meshes, actions = set(), set()
        for o in objs:
            if o.type == "MESH":
                if o.data.users > 1 and any(u.data is o.data and u not in objs for u in scene.objects):
                    o.data = o.data.copy()
                if o.data.name not in meshes:
                    meshes.add(o.data.name)
                    o.data.transform(Matrix.Scale(f, 4))
                    o.data.update()
            elif o.type == "EMPTY":
                o.empty_display_size *= f
            o.location = o.location * f
            mpi = o.matrix_parent_inverse.copy()
            mpi.translation = mpi.translation * f
            o.matrix_parent_inverse = mpi
            if "radius" in o.keys():
                o["radius"] = round(float(o["radius"]) * f, 3)
            act = o.animation_data.action if o.animation_data else None
            if act is not None and act.name not in actions:
                actions.add(act.name)
                for fc in _fcurves(act):
                    if fc.data_path == "location":
                        for kp in fc.keyframe_points:
                            kp.co[1] *= f
                            kp.handle_left[1] *= f
                            kp.handle_right[1] *= f
                        fc.update()
        bpy.context.view_layer.update()
        return len(objs)

    def place_model(scene, turn_deg=0.0):
        """Поворот вокруг вертикали, центр габарита в X = Y = 0, низ на Z = 0, origin кузова в (0, 0, 0). Поворот и масштаб кузова запекаются"""
        body, objs = _model(scene)
        vl = bpy.context.view_layer
        vl.update()
        rot = Matrix.Rotation(math.radians(turn_deg), 4, "Z")
        world = {o: o.matrix_world.copy() for o in objs}
        pts = [rot @ world[o] @ Vector(c) for o in objs if o.type == "MESH" for c in o.bound_box]
        if not pts:
            return False
        lo = [min(p[i] for p in pts) for i in range(3)]
        hi = [max(p[i] for p in pts) for i in range(3)]
        move = Matrix.Translation(Vector((-(lo[0] + hi[0]) * 0.5, -(lo[1] + hi[1]) * 0.5, -lo[2]))) @ rot
        bake = move @ world[body]
        if body.data.users > 1:
            body.data = body.data.copy()
        body.data.transform(bake)
        if bake.determinant() < 0.0:
            body.data.flip_normals()
        body.data.update()
        body.parent = None
        body.matrix_world = Matrix.Identity(4)
        vl.update()
        for o in body.children:   # только прямые дети: глубже они следуют за родителем
            o.matrix_parent_inverse = Matrix.Identity(4)
            o.matrix_world = move @ world[o]
        vl.update()
        return True

    class EC_OT_road_place(bpy.types.Operator):
        bl_idname = "ec_road.place"
        bl_label = "Поставить на дорогу"
        bl_description = "Центр в X = Y = 0, низ на Z = 0, origin кузова в начале; «±90°» ещё и поворачивает нос"
        bl_options = {"REGISTER", "UNDO"}
        turn: FloatProperty(default=0.0)

        def execute(self, context):
            body = _body(context.scene)
            if body is None or body.type != "MESH":
                self.report({"ERROR"}, "Нужен один меш с ролью body")
                return {"CANCELLED"}
            if not place_model(context.scene, self.turn):
                return {"CANCELLED"}
            return {"FINISHED"}

    def measure(context):
        """(размер в единицах, ошибка или None) по источнику s.scale_src"""
        s = settings()
        src = s.scale_src
        ob = context.active_object
        if src == "VERTS":
            if ob is None or ob.type != "MESH":
                return 0.0, "Выберите меш и две вершины в Edit Mode"
            if ob.mode == "EDIT":
                ob.update_from_editmode()
            v = [ob.matrix_world @ p.co for p in ob.data.vertices if p.select]
            return ((v[0] - v[1]).length, None) if len(v) == 2 else (0.0, "Нужно ровно 2 выделенных вершины")
        if src == "WHEEL_D":
            if ob is None or ob.type != "MESH":
                return 0.0, "Сделайте активным меш колеса"
            bmn, bmx = _bbox(ob)
            return bmx[2] - bmn[2], None
        _, objs = _model(context.scene)
        if not objs:
            return 0.0, "Нужен один объект с ролью body"
        if src == "WHEELBASE":
            ys = [o.matrix_world.translation.y for o in objs if (_role(o) or "").startswith("wheel_")]
            if not ys or max(ys) - min(ys) < TOL_AXIS:
                return 0.0, "Нужны роли wheel_<n> на двух осях"
            return max(ys) - min(ys), None
        skip = set()
        if src == "WIDTH":
            for o in objs:
                if _role(o) in MIRROR_ROLES:
                    skip.update([o] + list(o.children_recursive))
        boxes = [_bbox(o) for o in objs if o.type == "MESH" and o not in skip]
        if not boxes:
            return 0.0, "Нечего измерять"
        i = {"WIDTH": 0, "LENGTH": 1, "HEIGHT": 2}[src]
        return max(b[1][i] for b in boxes) - min(b[0][i] for b in boxes), None

    class EC_OT_road_measure(bpy.types.Operator):
        bl_idname = "ec_road.measure"
        bl_label = "Измерить"
        bl_description = "Считает множитель до нужного размера и пишет его в поле «Множитель». Модель не меняет"

        def execute(self, context):
            s = settings()
            val, err = measure(context)
            if err:
                self.report({"ERROR"}, err)
                return {"CANCELLED"}
            try:
                tgt = class_target(s.car_class, s.scale_src, _ref_size(s)) if s.target_mode == "CLASS" else size_in_units(s.target_value, s.target_mode)
                s.scale_factor = scale_factor(val, tgt)
            except ValueError as e:
                self.report({"ERROR"}, str(e))
                return {"CANCELLED"}
            self.report({"INFO"}, "Измерено %.3f, нужно %.3f: множитель ×%.5f" % (val, tgt, s.scale_factor))
            return {"FINISHED"}

    class EC_OT_road_scale(bpy.types.Operator):
        bl_idname = "ec_road.scale"
        bl_label = "Масштабировать модель"
        bl_description = "Кузов и части на «Множитель» вокруг начала координат; radius колёс тоже. Эталон не меняется"
        bl_options = {"REGISTER", "UNDO"}

        def execute(self, context):
            s = settings()
            f = s.scale_factor
            if _body(context.scene) is None or not 0.001 <= f <= 1000.0 or abs(f - 1.0) < 1e-5:
                self.report({"ERROR"}, "Нужны body и множитель, отличный от 1")
                return {"CANCELLED"}
            n = scale_model(context.scene, f)
            s.scale_factor = 1.0
            self.report({"INFO"}, "Масштаб ×%.5f, объектов: %d" % (f, n))
            return {"FINISHED"}

    class EC_OT_road_lamps(bpy.types.Operator):
        bl_idname = "ec_road.make_lamps"
        bl_label = "Лампы из выделенных"
        bl_description = "Выделенные меши ламп становятся Lamp0, Lamp1 (сверху вниз, слева направо) и детьми кузова"
        bl_options = {"REGISTER", "UNDO"}

        def execute(self, context):
            body = _body(context.scene)
            sel = [o for o in _selected_meshes(context) if o is not body]
            if body is None or not sel:
                self.report({"ERROR"}, "Нужны body и выделенные меши ламп")
                return {"CANCELLED"}

            def key(o):
                bmn, bmx = _bbox(o)
                return (-round((bmn[2] + bmx[2]) * 5), bmn[0] + bmx[0])
            sel.sort(key=key)
            for i, o in enumerate(sel):
                o.name = "ec_tmp_lamp%d" % i
            for i, o in enumerate(sel):
                o.name = "Lamp%d" % i
                _parent_keep(o, body)
            self.report({"INFO"}, "Ламп: %d" % len(sel))
            return {"FINISHED"}

    # ---------------------------------------------------------------- копии и сборка (как в ec_model_tools)
    def _adopt(child, parent):
        bpy.context.view_layer.update()
        _parent_keep(child, parent)

    def _model_collection(scene):
        col = bpy.data.collections.get("MODEL") or bpy.data.collections.new("MODEL")
        if col.name not in scene.collection.children:
            scene.collection.children.link(col)
        return col

    def static_copies(context, meshes, to_center):
        """Чистые копии мешей в позе текущего кадра: данные в мировых координатах, без родителей, анимации, поворота и масштаба.
        Свойства и роль переходят на копию (у источника роль снимается, чтобы не было двух)"""
        col = _model_collection(context.scene)
        context.view_layer.update()
        dg = context.evaluated_depsgraph_get()
        out = []
        for src in meshes:
            ev = src.evaluated_get(dg)
            world = ev.matrix_world.copy()
            me = bpy.data.meshes.new_from_object(ev)
            for i, slot in enumerate(src.material_slots):   # материал может висеть на объекте, а не на меше
                if i < len(me.materials):
                    me.materials[i] = slot.material
            me.transform(world)
            if world.determinant() < 0.0:
                me.flip_normals()
            name = DUP_SUFFIX.sub("", src.name)
            other = bpy.data.objects.get(name)
            if other is not None and other.get("ec_copy") is None:
                other.name = name + "_src"
            ob = bpy.data.objects.new(name, me)
            col.objects.link(ob)
            me.name = ob.name
            for k in ("role", "radius", "steer", "driven", "light_color"):
                if k in src.keys():
                    ob[k] = src[k]
            if "role" in src.keys():
                del src["role"]
            if to_center and me.vertices:
                cs = [v.co for v in me.vertices]
                c = Vector([(min(p[i] for p in cs) + max(p[i] for p in cs)) * 0.5 for i in range(3)])
                me.transform(Matrix.Translation(-c))
                ob.location = c
            ob["ec_copy"] = "copy"
            out.append(ob)
        context.view_layer.update()
        return out

    class EC_OT_road_static_body(bpy.types.Operator):
        bl_idname = "ec_road.static_body"
        bl_label = "Склеить статику в body"
        bl_description = ("Выделенные меши неподвижной части копируются в коллекцию MODEL и склеиваются в body (роль body, origin в нуле). "
                          "Меши не меняются; повторный запуск заменяет прежний body, его дети переходят к новому")
        bl_options = {"REGISTER", "UNDO"}

        def execute(self, context):
            scene = context.scene
            meshes = [o for o in _selected_meshes(context) if o.get("ec_copy") != "body"]
            if not meshes:
                self.report({"ERROR"}, "Выделите меши неподвижной части кузова")
                return {"CANCELLED"}
            old = [o for o in scene.objects if o.get("ec_copy") == "body"]
            foreign = [o for o in scene.objects if _role(o) == "body" and o not in old and o not in meshes]
            if foreign:
                self.report({"ERROR"}, "В сцене уже есть другой объект с role = body: «%s»" % foreign[0].name)
                return {"CANCELLED"}
            kids = []
            for o in old:
                for c in list(o.children):
                    mw = c.matrix_world.copy()
                    c.parent = None
                    c.matrix_world = mw
                    kids.append(c)
                bpy.data.objects.remove(o, do_unlink=True)
            copies = static_copies(context, meshes, False)
            body = copies[0]
            if len(copies) > 1:
                with context.temp_override(active_object=body, selected_editable_objects=list(copies), selected_objects=list(copies)):
                    bpy.ops.object.join()
            for k in ("radius", "steer", "driven"):
                if k in body.keys():
                    del body[k]
            body.name = "body"
            body.data.name = "body"
            body["role"] = "body"
            body["ec_copy"] = "body"
            for c in kids:
                _adopt(c, body)
            self.report({"INFO"}, "body собран из мешей: %d" % len(meshes))
            return {"FINISHED"}

    class EC_OT_road_clean_copy(bpy.types.Operator):
        bl_idname = "ec_road.clean_copy"
        bl_label = "Чистые копии мешей"
        bl_description = "Копии выделенных мешей в MODEL без родителей, анимации, поворота и масштаба; если есть body, копии становятся его детьми"
        bl_options = {"REGISTER", "UNDO"}

        def execute(self, context):
            meshes = [o for o in _selected_meshes(context) if o.get("ec_copy") is None]
            if not meshes:
                self.report({"ERROR"}, "Выделите меши (колёса, фонари, двери)")
                return {"CANCELLED"}
            copies = static_copies(context, meshes, settings().copy_center)
            body = _body(context.scene)
            if body is not None:
                for c in copies:
                    if c is not body:
                        _adopt(c, body)
            self.report({"INFO"}, "Копий: %d%s" % (len(copies), ", дети body" if body else ""))
            return {"FINISHED"}

    class EC_OT_road_parent_body(bpy.types.Operator):
        bl_idname = "ec_road.parent_body"
        bl_label = "Выделенное: детьми body"
        bl_description = "Как Ctrl+P, Keep Transform, но без выбора родителя вручную"
        bl_options = {"REGISTER", "UNDO"}

        def execute(self, context):
            body = _body(context.scene)
            if body is None:
                self.report({"ERROR"}, "Нужен ровно один объект с role = body")
                return {"CANCELLED"}
            n = 0
            for o in context.selected_objects:
                if o is body or o.parent is body:
                    continue
                _adopt(o, body)
                n += 1
            self.report({"INFO"}, "Детьми body: %d" % n)
            return {"FINISHED"}

    class EC_OT_road_check(bpy.types.Operator):
        bl_idname = "ec_road.check"
        bl_label = "Проверить модель"

        def execute(self, context):
            errs, _ = do_check(context.scene)
            self.report({"ERROR" if errs else "INFO"}, "Ошибок %d (отчёт в панели, в буфере и в тексте %s)" % (errs, REPORT_TEXT))
            return {"FINISHED"}

    def _gltf_kwargs(path):
        want = dict(filepath=path, export_format="GLB", export_extras=True, export_yup=True, export_apply=True, export_cameras=False,
                    export_lights=False, export_animations=True, use_selection=False, export_materials="EXPORT", export_texcoords=True,
                    export_normals=True, export_image_format="AUTO")
        try:
            have = set(bpy.ops.export_scene.gltf.get_rna_type().properties.keys())
        except Exception:
            return want
        return {k: v for k, v in want.items() if k in have}

    def export_path(scene):
        s = settings(scene)
        if s.export_path.strip():
            return bpy.path.abspath(s.export_path)
        stem = os.path.splitext(os.path.basename(bpy.data.filepath))[0] or "car"
        return os.path.join(DEFAULT_MODELS_DIR, KINDS[s.kind].models_subdir, stem, stem + ".glb")

    def do_export(scene=None):
        scene = scene or bpy.context.scene
        errs, _ = do_check(scene)
        if errs:
            return False, "Экспорт остановлен: в проверке ошибок %d" % errs
        path = export_path(scene)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        body = _body(scene)
        model = [body] + list(body.children_recursive)
        vl = bpy.context.view_layer
        selected = [o for o in vl.objects if o.select_get()]
        hidden = [o for o in model if o.hide_get()]
        for o in vl.objects:
            o.select_set(False)
        for o in model:   # эталоны и чужие объекты не выделены и в файл не попадают
            o.hide_set(False)
            o.select_set(True)
        kw = _gltf_kwargs(path)
        kw["use_selection"] = True
        try:
            bpy.ops.export_scene.gltf(**kw)
        finally:
            for o in vl.objects:
                o.select_set(False)
            for o in hidden:
                o.hide_set(True)
            for o in selected:
                if not o.hide_get():
                    o.select_set(True)
        return True, path

    class EC_OT_road_export(bpy.types.Operator):
        bl_idname = "ec_road.export"
        bl_label = "Экспорт .glb"

        def execute(self, context):
            ok, msg = do_export(context.scene)
            self.report({"INFO" if ok else "ERROR"}, ("Экспортировано: " if ok else "") + msg)
            return {"FINISHED" if ok else "CANCELLED"}

    class EC_OT_road_copy(bpy.types.Operator):
        bl_idname = "ec_road.copy_report"
        bl_label = "Копировать отчёт"

        def execute(self, context):
            context.window_manager.clipboard = LAST["text"]
            return {"FINISHED"}

    # ---------------------------------------------------------------- настройки и панель
    _ITEMS_CACHE = {}

    def _kind_items(self, context):
        return [(k.key, k.title, "") for k in KINDS.values()]

    def _role_items(self, context):
        key = settings().kind
        items = [(k, t, h) for (k, t, h) in KINDS[key].presets()]
        _ITEMS_CACHE[key] = items   # Blender держит ссылки на строки: список живёт в кэше
        return items

    class ECRoadSettings(bpy.types.PropertyGroup):
        kind: EnumProperty(name="Объект", items=_kind_items)
        role_template: EnumProperty(name="Шаблон роли", items=_role_items)
        custom_role: StringProperty(name="Своя роль", default="")
        car_class: EnumProperty(name="Класс", items=[(k, v["title"], "") for k, v in CAR_CLASSES.items()], default="car",
                                update=_fill_ref, description="Задаёт эталон, диапазоны проверки и типовые размеры масштаба")
        ref_length: FloatProperty(name="Длина", default=5.2, min=0.0, precision=2)
        ref_width: FloatProperty(name="Ширина", default=2.1, min=0.0, precision=2)
        ref_height: FloatProperty(name="Высота", default=1.7, min=0.0, precision=2)
        ref_wheelbase: FloatProperty(name="База", default=3.1, min=0.0, precision=2)
        ref_wheel_d: FloatProperty(name="Диаметр колеса", default=0.72, min=0.0, precision=2, description="Единицы: 1 ед. = 10 мм модели")
        copy_center: BoolProperty(name="Origin копии в центре", default=True, description="Для колёс: origin в центре габарита копии")
        ind_style: EnumProperty(name="Вид", items=[(k, v["title"], "") for k, v in INDICATOR_STYLES.items()], default="signal")
        scale_src: EnumProperty(name="Измерять", items=[("LENGTH", "Длина (Y)", ""), ("WIDTH", "Ширина (X)", ""), ("HEIGHT", "Высота (Z)", ""),
                                ("WHEELBASE", "База", ""), ("WHEEL_D", "Диаметр активного колеса", ""), ("VERTS", "Две вершины", "")], default="LENGTH")
        target_mode: EnumProperty(name="Нужный размер", items=[("CLASS", "Как у эталона", ""), ("REAL", "Метры натуры (1:87)", ""),
                                  ("MM", "Мм модели H0", "")], default="CLASS")
        target_value: FloatProperty(name="Значение", default=4.5, min=0.001, precision=3)
        scale_factor: FloatProperty(name="Множитель", default=1.0, min=0.001, max=1000.0, precision=5)
        steer_front: BoolProperty(name="Передняя ось рулевая", default=True)
        drive: EnumProperty(name="Привод", items=[("REAR", "Задний", ""), ("FRONT", "Передний", ""), ("ALL", "Полный", ""), ("NONE", "Нет", "")], default="REAR")
        export_path: StringProperty(name="Путь экспорта", subtype="FILE_PATH", default="",
                                    description="Пусто: data/models/<вид>/<имя .blend>/<имя .blend>.glb в каталоге моделей игры")
        show_info: BoolProperty(name="Показывать INFO", default=True)

    class EC_PT_road(bpy.types.Panel):
        bl_label = "EC Road: автодороги"
        bl_idname = "EC_PT_road"
        bl_space_type = "VIEW_3D"
        bl_region_type = "UI"
        bl_category = "EC Road"

        def draw(self, context):
            s = settings()
            kind = KINDS[s.kind]
            lay = self.layout
            lay.prop(s, "kind")
            car = kind.key == "car"
            lay.prop(s, "car_class" if car else "ind_style")
            if car:
                col = lay.column(align=True)
                col.label(text="Эталон, ед. (1 ед. = 10 мм модели)")
                for k in ("ref_length", "ref_width", "ref_height", "ref_wheelbase", "ref_wheel_d"):
                    if k != "ref_wheelbase" or s.car_class not in TOWED:
                        col.prop(s, k)
            row = lay.row(align=True)
            row.operator("ec_road.refs", icon="MESH_GRID")
            row.operator("ec_road.refs_clear", text="", icon="X")
            b = lay.box()
            b.label(text="1. Роли")
            act = context.active_object
            sel = list(context.selected_objects)
            if not sel:
                b.label(text="Объект не выделен")
            if act in sel:   # активный первым
                sel.remove(act)
                sel.insert(0, act)
            for o in sel[:8]:
                data = getattr(o, "data", None)
                data_role = data.get("role") if data is not None and hasattr(data, "get") else None
                props = {k: o[k] for k in ("radius", "steer", "driven") if k in o.keys()}
                b.label(text=role_text(kind.key, o.name, _role(o), data_role, props), icon="CHECKMARK" if _role(o) else "DOT")
            if len(sel) > 8:
                b.label(text="… ещё выделено: %d" % (len(sel) - 8))
            b.prop(s, "role_template", text="")
            b.operator("ec_road.assign_role", text="Назначить из шаблона").custom = False
            row = b.row()
            row.prop(s, "custom_role", text="")
            row.operator("ec_road.assign_role", text="Своя").custom = True
            b.operator("ec_road.clear_role")
            b = lay.box()
            b.label(text="2. Подготовка")
            if car:
                b.operator("ec_road.static_body")
                b.operator("ec_road.clean_copy")
                b.prop(s, "copy_center")
            b.operator("ec_road.parent_body")
            b.operator("ec_road.apply_transforms")
            row = b.row(align=True)
            row.operator("ec_road.place").turn = 0.0
            row.operator("ec_road.place", text="+90°").turn = 90.0
            row.operator("ec_road.place", text="−90°").turn = -90.0
            if car:
                if s.car_class not in TOWED:
                    b.prop(s, "steer_front")
                    b.prop(s, "drive")
                b.operator("ec_road.make_wheels")
                b.operator("ec_road.make_points")
                sc = lay.box()
                sc.label(text="Масштаб")
                sc.prop(s, "scale_src")
                sc.prop(s, "target_mode")
                if s.target_mode != "CLASS":
                    sc.prop(s, "target_value")
                sc.operator("ec_road.measure", icon="DRIVER_DISTANCE")
                sc.prop(s, "scale_factor")
                sc.operator("ec_road.scale", icon="FULLSCREEN_ENTER")
            else:
                b.operator("ec_road.make_lamps")
                b.operator("ec_road.make_points", text="Создать Click")
            b = lay.box()
            b.label(text="3. Экспорт")
            b.prop(s, "export_path")
            b.operator("ec_road.export")
            b = lay.box()
            b.label(text="4. Проверка")
            b.operator("ec_road.check")
            b.prop(s, "show_info")
            shown = 0
            for lv, t in LAST["lines"]:
                if lv in ("ERROR", "WARN", "SUMMARY") or (lv == "INFO" and s.show_info):
                    b.label(text=("[%s] %s" % (lv, t)) if lv != "SUMMARY" else t, icon={"ERROR": "ERROR", "WARN": "INFO"}.get(lv, "NONE"))
                    shown += 1
                    if shown >= 24:
                        b.label(text="… остальное: «Копировать отчёт» или текст %s" % REPORT_TEXT)
                        break
            b.operator("ec_road.copy_report")

    CLASSES = (ECRoadSettings, EC_OT_road_assign_role, EC_OT_road_clear_role, EC_OT_road_apply, EC_OT_road_wheels, EC_OT_road_points,
               EC_OT_road_refs, EC_OT_road_refs_clear, EC_OT_road_place, EC_OT_road_measure, EC_OT_road_scale, EC_OT_road_lamps,
               EC_OT_road_static_body, EC_OT_road_clean_copy, EC_OT_road_parent_body,
               EC_OT_road_check, EC_OT_road_export, EC_OT_road_copy, EC_PT_road)

    def register():
        for c in CLASSES:
            bpy.utils.register_class(c)
        bpy.types.Scene.ec_road = PointerProperty(type=ECRoadSettings)

    def unregister():
        for c in reversed(CLASSES):
            bpy.utils.unregister_class(c)
        del bpy.types.Scene.ec_road


def _argv():
    a = sys.argv
    return a[a.index("--") + 1:] if "--" in a else []


def main_cli(args):
    """blender -b файл.blend -P ec_road_tools.py -- check|export [--id ID] [--kind car]"""
    cmd = args[0] if args else "check"
    kind = args[args.index("--kind") + 1] if "--kind" in args else "car"
    register()
    bpy.context.scene.ec_road.kind = kind
    if "--variant" in args:
        setattr(bpy.context.scene.ec_road, "car_class" if kind == "car" else "ind_style", args[args.index("--variant") + 1])
    errs, _ = do_check()
    if cmd == "export" and errs == 0:
        if "--id" in args:
            bpy.context.scene.ec_road.export_path = os.path.join(DEFAULT_MODELS_DIR, KINDS[kind].models_subdir, args[args.index("--id") + 1], args[args.index("--id") + 1] + ".glb")
        ok, msg = do_export()
        print(("Экспортировано: " if ok else "") + msg)
        sys.exit(0 if ok else 1)
    sys.exit(1 if errs else 0)

"""
if HAVE_BPY:
    if _argv() and _argv()[0] in ("check", "export"):
        main_cli(_argv())
    else:
        try:
            register()
        except Exception as e:   # повторный запуск скрипта из Text: классы уже зарегистрированы
            print("[ec_road_tools] register:", e)
"""
if HAVE_BPY:
    if _argv() and _argv()[0] in ("check", "export"):
        main_cli(_argv())
    elif __name__ == "__main__":
        try:
            register()
        except Exception as e:   # повторный запуск скрипта из Text: классы уже зарегистрированы
            print("[ec_road_tools] register:", e)