"""ec_road_tools: помощник Blender для экспорта объектов автодорог в ec-project (ATTN_28 D8, шпаргалка: tools/blender/CHEATSHEET_ROAD.md).

Как пользоваться
  1. В Blender открыть вкладку Scripting, Open, выбрать этот файл, Run Script. В 3D-окне справа (клавиша N) появится вкладка «EC Road».
     Постоянно: Edit, Preferences, Add-ons, Install from Disk, выбрать этот файл (Blender 4.2 и новее покажет предупреждение про legacy-аддон: это нормально).
  2. Без интерфейса (проверка перед коммитом):
        blender -b <файл>.blend -P tools/blender/ec_road_tools.py -- check [--kind car]
        blender -b <файл>.blend -P tools/blender/ec_road_tools.py -- export --id <id> [--kind car]
     Код возврата 1, если проверка нашла ошибки.
  3. Логику проверки можно прогнать без Blender на готовом снимке сцены: python tools/blender/ec_road_tools_selftest.py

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
    "version": (1, 0, 0),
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
        Role("headlight_l", "headlight_l: фара левая (белая)", "empty", False, group="light"),
        Role("headlight_r", "headlight_r: фара правая (белая)", "empty", False, group="light"),
        Role("taillight_l", "taillight_l: задний фонарь левый (красный, стоп)", "empty", False, group="light"),
        Role("taillight_r", "taillight_r: задний фонарь правый (красный, стоп)", "empty", False, group="light"),
        Role("turn_fl", "turn_fl: поворотник передний левый", "empty", False, group="light"),
        Role("turn_fr", "turn_fr: поворотник передний правый", "empty", False, group="light"),
        Role("turn_rl", "turn_rl: поворотник задний левый", "empty", False, group="light"),
        Role("turn_rr", "turn_rr: поворотник задний правый", "empty", False, group="light"),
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
        "bumper_f": (0, 1), "bumper_r": (0, -1), "ir_rx": (0, 1), "ir_tx": (0, -1),
    }

    def check(self, snap, opts):
        return check_car(snap, opts)

    def default_points(self, dims):
        w, ln, h = dims["width"], dims["length"], dims["height"]
        cy = dims["center_y"]
        yf, yr = cy + ln * 0.5, cy - ln * 0.5
        fa = dims.get("front_axle_y", cy + ln * 0.3)
        zl = max(h * 0.30, 0.2)
        return {
            "headlight_l": (-w * 0.32, yf, zl), "headlight_r": (w * 0.32, yf, zl),
            "taillight_l": (-w * 0.32, yr, zl), "taillight_r": (w * 0.32, yr, zl),
            "turn_fl": (-w * 0.42, yf, zl), "turn_fr": (w * 0.42, yf, zl),
            "turn_rl": (-w * 0.42, yr, zl), "turn_rr": (w * 0.42, yr, zl),
            "bumper_f": (0.0, yf, zl), "bumper_r": (0.0, yr, zl),
            "guide_point": (0.0, fa, 0.0),
            "ir_rx": (0.0, yf, zl * 1.2), "ir_tx": (0.0, yr, zl * 1.2),
            "hall_sensor": (0.0, fa - ln * 0.05, 0.1), "charger_rx": (0.0, cy, 0.1),
        }


KINDS = {"car": CarKind()}


# ================================================================ чистая проверка по снимку сцены
# Снимок: список словарей-объектов
#   {name, type ("MESH"|"EMPTY"|"OTHER"), role, parent (имя или None), loc (мировая позиция), rot (локальный Euler, рад), scale (локальный),
#    bmin, bmax (мировой габарит меша; у пустышки равны loc), tris, mats [имена материалов], uv (число карт), props {radius, steer, driven}, actions [имена]}
# opts: {"unit_scale": 1.0}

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
    mn = [min(o["bmin"][i] for o in meshes) for i in range(3)]
    mx = [max(o["bmax"][i] for o in meshes) for i in range(3)]
    length, width, height = mx[1] - mn[1], mx[0] - mn[0], mx[2] - mn[2]
    cx, cy = (mx[0] + mn[0]) * 0.5, (mx[1] + mn[1]) * 0.5
    nums.update({"length": length, "width": width, "height": height, "center_x": cx, "center_y": cy, "min_z": mn[2]})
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
    if len(wheels) < 4:
        err("Колёс (роль wheel_<n>) %d, нужно не меньше 4" % len(wheels))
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
    if wheels and not any(int(w.get("props", {}).get("steer", 0)) == 1 for w in wheels):
        warn("Ни одно колесо не рулевое (steer = 1): передние колёса не будут поворачиваться по кривизне провода")
    if wheels and not any(int(w.get("props", {}).get("driven", 0)) == 1 for w in wheels):
        warn("Ни одно колесо не ведущее (driven = 1): вращение колёс считается по мотору, ведущие нужны для буксования")
    if wheels:
        rs = [float(w.get("props", {}).get("radius", 0)) for w in wheels if "radius" in w.get("props", {})]
        ys = sorted({round(w["loc"][1], 2) for w in wheels})
        if rs:
            nums["wheel_radius"] = sum(rs) / len(rs)
        if len(ys) >= 2:
            nums["wheelbase"] = ys[-1] - ys[0]
            nums["front_axle_y"] = ys[-1]
        wx = [abs(w["loc"][0]) for w in wheels]
        if wx:
            nums["track"] = 2.0 * (sum(wx) / len(wx))
    for w in wheels:
        if not _is_descendant(by_name, w, body["name"]):
            err("«%s»: колесо не вложено в кузов (Ctrl+P, Object (Keep Transform))" % w["name"])

    # --- свет и точки
    for key in kind.RECOMMENDED:
        if not any(o.get("role") == key for o in model):
            warn("Нет роли %s (рекомендуется): в игре будет позиция по умолчанию" % key)
    for key in kind.OPTIONAL_INFO:
        if not any(o.get("role") == key for o in model):
            info("Нет точки %s: в игре позиция по умолчанию" % key)
    for o in model:
        sg = kind.SIGNS.get(o.get("role"))
        if sg:
            sx, sy = sg
            if sx and o["loc"][0] * sx < -0.05:
                warn("«%s» (%s): по X %.2f, ожидалась %s сторона (правый борт по ходу это +X)" % (o["name"], o["role"], o["loc"][0], "правая" if sx > 0 else "левая"))
            if sy and o["loc"][1] * sy < -0.05:
                warn("«%s» (%s): по Y %.2f, ожидался %s конец (нос это +Y)" % (o["name"], o["role"], o["loc"][1], "передний" if sy > 0 else "задний"))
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
    out.append("CarConfig: length = %.2f, width = %.2f, height = %.2f%s" % (
        nums.get("length", 0.0), nums.get("width", 0.0), nums.get("height", 0.0),
        (", wheel_radius = %.2f" % nums["wheel_radius"]) if "wheel_radius" in nums else ""))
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
    for t in format_numbers(nums):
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

    def do_check(scene=None):
        scene = scene or bpy.context.scene
        kind_key = settings(scene).kind
        snap = snapshot_scene(scene)
        lines, nums, errs = run_check(kind_key, snap, {"unit_scale": scene.unit_settings.scale_length})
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
            for o in context.selected_objects:
                o["role"] = role
            self.report({"INFO"}, "Роль %s у %d объектов" % (role, len(context.selected_objects)))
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
                o["steer"] = 1 if (front and s.steer_front) else 0
                o["driven"] = 1 if (s.drive == "ALL" or (s.drive == "FRONT" and front) or (s.drive == "REAR" and rear)) else 0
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
            _, nums = kind.check(snap, {"unit_scale": scene.unit_settings.scale_length})
            if "length" not in nums:
                self.report({"ERROR"}, "Не удалось определить габарит")
                return {"CANCELLED"}
            have = {_role(o) for o in scene.objects}
            made = 0
            for role, pos in kind.default_points(nums).items():
                if role in have:
                    continue
                e = bpy.data.objects.new("pt_" + role, None)
                e.empty_display_type = "ARROWS" if role.startswith(("headlight", "taillight", "turn")) else "PLAIN_AXES"
                e.empty_display_size = 0.4
                context.collection.objects.link(e)
                e.matrix_world = Matrix.Translation(Vector(pos))
                _parent_keep(e, body)
                e["role"] = role
                made += 1
            self.report({"INFO"}, "Создано точек: %d" % made)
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
        keep = []
        for o in scene.objects:   # экспортируется только кузов с вложенным: чужое скрываем на время
            inside = o is body or (o.parent is not None and _chain_has(o, body))
            if not inside and not o.hide_get():
                o.hide_set(True)
                keep.append(o)
        try:
            bpy.ops.export_scene.gltf(**_gltf_kwargs(path))
        finally:
            for o in keep:
                o.hide_set(False)
        return True, path

    def _chain_has(o, body):
        p = o.parent
        n = 0
        while p is not None and n < 64:
            if p is body:
                return True
            p = p.parent
            n += 1
        return False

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
            b = lay.box()
            b.label(text="1. Роли")
            b.prop(s, "role_template", text="")
            b.operator("ec_road.assign_role", text="Назначить из шаблона").custom = False
            row = b.row()
            row.prop(s, "custom_role", text="")
            row.operator("ec_road.assign_role", text="Своя").custom = True
            b.operator("ec_road.clear_role")
            b = lay.box()
            b.label(text="2. Подготовка")
            b.operator("ec_road.apply_transforms")
            if kind.key == "car":
                b.prop(s, "steer_front")
                b.prop(s, "drive")
                b.operator("ec_road.make_wheels")
            b.operator("ec_road.make_points")
            b = lay.box()
            b.label(text="3. Проверка")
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
            b = lay.box()
            b.label(text="4. Экспорт")
            b.prop(s, "export_path")
            b.operator("ec_road.export")

    CLASSES = (ECRoadSettings, EC_OT_road_assign_role, EC_OT_road_clear_role, EC_OT_road_apply, EC_OT_road_wheels, EC_OT_road_points,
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