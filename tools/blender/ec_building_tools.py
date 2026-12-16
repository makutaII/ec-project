"""ec_building_tools: помощник Blender для пакетов блоков зданий ec-project (ATTN_29 §29.10, этап BG0; шпаргалка: tools/blender/CHEATSHEET_BUILDING.md).

Как пользоваться
  1. В Blender открыть вкладку Scripting, Open, выбрать этот файл, Run Script. В 3D-окне справа (клавиша N) появится вкладка «EC Building».
     Постоянно: Edit, Preferences, Add-ons, Install from Disk, выбрать этот файл. Работает рядом с ec_model_tools.py и ec_room_tools.py: имена не пересекаются.
  2. Без интерфейса (проверка перед коммитом):
        blender -b art/blender/brick_pack.blend -P tools/blender/ec_building_tools.py -- check
        blender -b art/blender/brick_pack.blend -P tools/blender/ec_building_tools.py -- export --style brick
     Код возврата `check`: 1, если проверка нашла ошибки. Экспорт при ошибках всё равно пишет файл (код возврата 0, в выводе строка «С ОШИБКАМИ» и отчёт).

Что делает
  Эталон: коллекция EC_REF_Building с блоками, деталью и слотом, которые проходят все правила. Не входит ни в проверку, ни в экспорт.
  Рабочая коллекция: EC_Pack с корнем пакета (Empty, role = bld_pack). Блоки эталона копируются в неё кнопкой и правятся как свои.
  Проверка по шагам (семь шагов, у каждого своя кнопка и свой отчёт): структура, имена и роли, трансформы и origin, сетка 0.5, стыки, слоты и детали,
  материалы и бюджет. Правила написаны один раз над «снимком» сцены, поэтому их же будет запускать glb_preflight (этап BG2).
  Экспорт: корень пакета с потомками в .glb, затем проверка готового файла: все ли роли дошли до extras.
Из Blender ничего не пишется в репозиторий, кроме самого .glb.

Единицы: 1 единица Blender = 1 ю = 1 см модели H0, около 0.87 м прототипа (ATTN_24 §24.2), Unit Scale 1.0. Сетка блоков 0.5 ю (решение автора, ATTN_29 §29.10).
Оси Blender: +Z вверх, стена идёт вдоль +X, наружная грань стены смотрит в -Y (в Godot это +Z, лицом к зрителю), толщина уходит в +Y.
"""
bl_info = {
    "name": "EC building tools",
    "author": "ec-project",
    "version": (1, 0, 0),
    "blender": (4, 2, 0),
    "location": "3D Viewport > Sidebar (N) > EC Building",
    "description": "Пакеты блоков зданий для ec-project: эталон, проверка по шагам, экспорт .glb",
    "category": "Import-Export",
}

import json
import math
import os
import re
import struct
import sys
from pathlib import Path

try:
    import bpy
except ImportError:  # правила можно запускать и без Blender (tools/test_building_pack.py)
    bpy = None

# ---------------------------------------------------------------- правила (ATTN_29 §29.10; держать в синхроне с документом)

UNIT = 1.0                 # Unit Scale сцены
MODULE = 0.5               # шаг сетки блоков, ю
GRID_TOL = 0.01            # допуск на сетку и origin, ю
SLOT_STEP = 0.1            # шаг размеров слота, ю
DETAIL_SLOT_TOL = 0.25     # допуск размера детали относительно слота, ю
ROLE_RE = re.compile(r"^[a-z][a-z0-9_]*$")
NAME_RE = re.compile(r"^[A-Za-z0-9_]+$")
STYLE_RE = re.compile(r"^[a-z][a-z0-9_]{1,23}$")
DUP_SUFFIX = re.compile(r"[.]\d{3,}$")
DEFAULT_NAMES = re.compile(r"^(Cube|Plane|Sphere|Cylinder|Cone|Torus|Circle|Empty|Suzanne|Light|Camera|Icosphere|Grid)(\.\d+)?$", re.I)

ROLE_PACK = "bld_pack"
# блоки: роль -> (сегмент, подпись, подсказка)
BLOCK_ROLES = {
    "blk_found_corner": ("found", "фундамент: угол", "Угловой блок фундамента (цоколя). Занимает квадрат угла, высота цоколя."),
    "blk_found_span": ("found", "фундамент: между углов", "Рядовой блок фундамента между углами. Толщина не меньше толщины стены."),
    "blk_wall_corner_low": ("wall", "стена: угол, нижний этаж", "Угловой блок нижнего этажа (стоит на фундаменте)."),
    "blk_wall_corner_mid": ("wall", "стена: угол, средний этаж", "Угловой блок промежуточных этажей."),
    "blk_wall_corner_up": ("wall", "стена: угол, верхний этаж", "Угловой блок верхнего этажа (под крышей, карниз)."),
    "blk_wall_span_low": ("wall", "стена: между углов, нижний этаж", "Рядовой блок нижнего этажа между углами. Сюда ставятся слоты окон и двери."),
    "blk_wall_span_mid": ("wall", "стена: между углов, средний этаж", "Рядовой блок промежуточных этажей. Слоты окон."),
    "blk_wall_span_up": ("wall", "стена: между углов, верхний этаж", "Рядовой блок верхнего этажа под крышей. Слоты окон."),
    "blk_roof_slope": ("roof", "крыша: скат", "Рядовой блок ската. Конёк вдоль X."),
    "blk_roof_eave_corner": ("roof", "крыша: угол карниза", "Угловой блок ската (свес над углом)."),
    "blk_roof_ridge": ("roof", "крыша: конёк", "Рядовой блок конька."),
    "blk_roof_ridge_end": ("roof", "крыша: торец конька", "Торцевой блок конька."),
    "blk_roof_gable": ("roof", "крыша: фронтон", "Треугольный блок торцевой стены под скатами."),
}
DETAIL_TYPES = ("window", "door", "chimney", "shutter")
SLOT_TYPES = ("window", "door", "chimney")
DETAIL_RE = re.compile(r"^det_(window|door|chimney|shutter)_(\d+)$")
SLOT_RE = re.compile(r"^slot_(window|door|chimney)$")
VARIANT_RE = re.compile(r"^(blk_[a-z0-9_]+?)_v(\d+)$")

# материалы: пять групп покраски v2 (порядок как у BuildingStyles.Surf в игре)
MAT_GROUPS = (
    ("wall", "paint_wall", "стены"),
    ("roof", "paint_roof", "крыша"),
    ("plinth", "paint_plinth", "цоколь и фундамент"),
    ("trim", "trim_", "отделка: рамы, карнизы, двери"),
    ("glass", "glass_", "стекло"),
)

# бюджет треугольников (предварительно, уточняется замером на этапе BG4)
TRI_BLOCK_WARN, TRI_BLOCK_ERROR = 600, 2000
TRI_DETAIL_WARN, TRI_DETAIL_ERROR = 400, 1500
TRI_PACK_WARN, TRI_PACK_ERROR = 40000, 80000

STEPS = (
    (1, "Структура", "Единицы, один корень пакета со стилем, вложенность объектов."),
    (2, "Имена и роли", "Имена узлов, роли блоков, деталей и слотов, дубли, полнота набора."),
    (3, "Трансформы и origin", "Нулевой поворот, масштаб 1, origin блока в минимальном углу, origin детали по правилу."),
    (4, "Сетка 0.5", "Размеры блоков кратны модулю 0.5 ю."),
    (5, "Стыки блоков", "Высота этажа одна на стиль, углы не тоньше стены, фундамент не уже стены."),
    (6, "Слоты и детали", "Слоты внутри блока, нужного типа и размера; размеры деталей подходят слотам."),
    (7, "Материалы и бюджет", "Принципиальный BSDF, пять групп материалов, треугольники блоков и пакета."),
)


def parse_role(role):
    """Разбор роли без bpy. Возвращает (вид, база, номер, сегмент) или None.
    вид: pack | block | detail | slot; номер: вариант блока (_v2 даёт 2, иначе 1) или номер детали"""
    if not isinstance(role, str):
        return None
    if role == ROLE_PACK:
        return ("pack", role, 1, "pack")
    base, var = role, 1
    m = VARIANT_RE.match(role)
    if m:
        base, var = m.group(1), int(m.group(2))
        if var < 2:
            return None
    if base in BLOCK_ROLES:
        return ("block", base, var, BLOCK_ROLES[base][0])
    m = DETAIL_RE.match(role)
    if m:
        return ("detail", "det_" + m.group(1), int(m.group(2)), m.group(1))
    m = SLOT_RE.match(role)
    if m:
        return ("slot", role, 1, m.group(1))
    return None


def compose_role(preset, variant):
    """Роль из шаблона и номера: блок _v<N> при N > 1, деталь det_<тип>_<N>, остальное как есть"""
    n = max(1, int(variant))
    if preset in BLOCK_ROLES:
        return preset if n == 1 else "%s_v%d" % (preset, n)
    if preset in ("det_" + t for t in DETAIL_TYPES):
        return "%s_%d" % (preset, n)
    return preset


def _f(v):
    return "%.3f" % v


def _fv(v):
    return "(%s)" % ", ".join(_f(x) for x in v)


def _dims(o):
    lo, hi, sc = o["bmin"], o["bmax"], o["scale"]
    return tuple((hi[i] - lo[i]) * abs(sc[i]) for i in range(3))


def _on_grid(v, module=MODULE):
    k = round(v / module)
    return k >= 1 and abs(v - k * module) <= GRID_TOL


def _near(a, b, tol=GRID_TOL):
    return abs(a - b) <= tol


def _ident(o):
    """Нулевой поворот и единичный масштаб"""
    return all(abs(x) < 0.01 for x in o["rot"]) and all(_near(s, 1.0, 1e-4) for s in o["scale"])


def _is_mesh(o):
    return o.get("type") == "MESH" and o.get("bmin") is not None


def _elements(snap, kinds=("block", "detail")):
    out = []
    for o in snap["objects"]:
        p = parse_role(o.get("role"))
        if p and p[0] in kinds and _is_mesh(o):
            out.append((o, p))
    return out


def _find_root(snap):
    roots = [o for o in snap["objects"] if o.get("role") == ROLE_PACK]
    return roots[0] if len(roots) == 1 else None


def _descendants_of(snap, root):
    by = {o["name"]: o for o in snap["objects"]}
    out = set()
    for o in snap["objects"]:
        cur, guard = o, 0
        while cur is not None and guard < 64:
            par = cur.get("parent")
            if par == root["name"]:
                out.add(o["name"])
                break
            cur = by.get(par)
            guard += 1
    return out


class _Items:
    def __init__(self):
        self.items = []

    def __call__(self, level, text, node=None):
        self.items.append((level, text, node))


# ---- шаг 1

def step_structure(snap):
    add = _Items()
    if abs(snap.get("unit_scale", UNIT) - UNIT) > 1e-9:
        add("ERROR", "Unit Scale = %.4f, нужен %.2f: 1 единица Blender = 1 ю = 1 см модели (ATTN_24 §24.2)." % (snap.get("unit_scale", 0.0), UNIT))
    if snap.get("unit_system", "METRIC") != "METRIC":
        add("WARN", "Единицы %s, нужны Metric." % snap.get("unit_system"))
    objs = snap["objects"]
    if not objs:
        add("ERROR", "В сцене нет объектов пакета (кроме эталона). Кнопка «Создать рабочую коллекцию» в блоке 1.")
        return add.items
    roots = [o for o in objs if o.get("role") == ROLE_PACK]
    if not roots:
        add("ERROR", "Нет корня пакета: нужен Empty с Custom Property role = %s. Кнопка «Создать рабочую коллекцию»." % ROLE_PACK)
        return add.items
    if len(roots) > 1:
        add("ERROR", "Корней пакета %d (%s), нужен ровно один." % (len(roots), ", ".join(r["name"] for r in roots)))
        return add.items
    root = roots[0]
    if root.get("type") != "EMPTY":
        add("ERROR", "Корень пакета должен быть пустышкой (Empty), а не %s." % root.get("type"), root["name"])
    if root.get("parent"):
        add("ERROR", "Корень пакета не должен иметь родителя.", root["name"])
    props = root.get("props", {})
    style = props.get("style")
    if not isinstance(style, str) or not style:
        add("ERROR", "У корня нет Custom Property style (id стиля, например brick). Он станет именем файла пакета.", root["name"])
    elif not STYLE_RE.match(style):
        add("ERROR", "style '%s': нужны a-z, 0-9, _, начало с буквы, длина 2..24." % style, root["name"])
    mod = props.get("module")
    if mod is None:
        add("INFO", "У корня нет module: принят %s ю (решение автора)." % MODULE, root["name"])
    elif not isinstance(mod, (int, float)) or abs(mod - MODULE) > 1e-6:
        add("ERROR", "module = %s, сетка пакета зафиксирована: %s ю." % (mod, MODULE), root["name"])
    if any(abs(x) > 1e-4 for x in root["loc"]) or not _ident(root):
        add("ERROR", "Корень пакета должен стоять в начале координат без поворота и масштаба (loc %s, rot %s, scale %s)." % (_fv(root["loc"]), _fv(root["rot"]), _fv(root["scale"])), root["name"])
    inside = _descendants_of(snap, root)
    by = {o["name"]: o for o in objs}
    for o in objs:
        if o is root:
            continue
        if o["name"] not in inside:
            add("WARN", "Объект вне корня пакета: в экспорт не попадёт.", o["name"])
            continue
        p = parse_role(o.get("role"))
        if p is None:
            continue
        par = by.get(o.get("parent"))
        if p[0] in ("block", "detail") and (par is None or par is not root):
            add("ERROR", "Блок и деталь должны быть прямыми детьми корня пакета (родитель сейчас '%s')." % o.get("parent"), o["name"])
        if p[0] == "slot":
            pp = parse_role(par.get("role")) if par else None
            if pp is None or pp[0] != "block":
                add("ERROR", "Слот должен быть ребёнком блока (родитель сейчас '%s')." % o.get("parent"), o["name"])
        if p[0] == "pack":
            add("ERROR", "Роль %s у вложенного объекта: корень должен быть один." % ROLE_PACK, o["name"])
    return add.items


# ---- шаг 2

def step_names(snap):
    add = _Items()
    root = _find_root(snap)
    seen = {}
    for o in snap["objects"]:
        name, role = o["name"], o.get("role")
        if not NAME_RE.match(name):
            add("ERROR", "Имя узла '%s': только A-Z, a-z, 0-9, _ (по имени строится id зоны покраски, пробелы и кириллица ломают его)." % name, name)
        if DUP_SUFFIX.search(name):
            add("ERROR", "Имя узла '%s' с хвостом .001: дубль. Переименуйте (кнопка «Имя по роли»)." % name, name)
        if DEFAULT_NAMES.match(name):
            add("WARN", "Имя по умолчанию '%s': в пакете каждый узел называется по роли." % name, name)
        if role is None:
            if o.get("type") == "MESH":
                add("WARN", "У меша нет роли: он не попадёт в каталог пакета.", name)
            continue
        if not isinstance(role, str) or not ROLE_RE.match(role):
            add("ERROR", "Роль '%s': только a-z, 0-9, _, начинается с буквы." % (role,), name)
            continue
        p = parse_role(role)
        if p is None:
            add("ERROR", "Неизвестная роль '%s'. Допустимы: bld_pack, blk_<сегмент>_<вид>[_v<N>], det_<тип>_<N>, slot_<тип>." % role, name)
            continue
        if p[0] in ("block", "detail"):
            if o.get("type") != "MESH":
                add("ERROR", "Роль '%s' ставится на меш, а не на %s." % (role, o.get("type")), name)
            elif seen.get(role):
                add("ERROR", "Две части с ролью '%s' (%s и %s). Для варианта блока используйте _v2, _v3." % (role, seen[role], name), name)
            seen.setdefault(role, name)
        if p[0] == "slot" and o.get("type") != "EMPTY":
            add("ERROR", "Слот это пустышка (Empty), а не %s." % o.get("type"), name)
    # варианты без базового блока
    roles = {parse_role(o.get("role")) for o in snap["objects"] if parse_role(o.get("role"))}
    bases = {p[1] for p in roles if p[0] == "block" and p[2] == 1}
    for p in sorted(roles):
        if p[0] == "block" and p[2] > 1 and p[1] not in bases:
            add("WARN", "Есть вариант %s_v%d, но нет основного блока %s." % (p[1], p[2], p[1]))
    # полнота: что подставит замена
    present_blocks = {p[1] for p in roles if p[0] == "block"}
    missing = [r for r in BLOCK_ROLES if r not in present_blocks]
    if root is not None and missing:
        add("INFO", "В пакете нет блоков: %s. Недостающее подставит процедурная замена v1." % ", ".join(missing))
    present_det = {p[3] for p in roles if p[0] == "detail"}
    miss_det = [t for t in DETAIL_TYPES if t not in present_det]
    if root is not None and miss_det:
        add("INFO", "В пакете нет деталей: %s (замена v1)." % ", ".join(miss_det))
    return add.items


# ---- шаг 3

def step_transforms(snap):
    add = _Items()
    for o in snap["objects"]:
        p = parse_role(o.get("role"))
        if p is None or p[0] == "pack":
            continue
        name = o["name"]
        if any(s < 0 for s in o["scale"]):
            add("ERROR", "Отрицательный масштаб %s: нормали вывернуты. Примените масштаб и пересчитайте нормали." % _fv(o["scale"]), name)
        elif not all(_near(s, 1.0, 1e-4) for s in o["scale"]):
            add("ERROR", "Масштаб %s, нужен (1, 1, 1): кнопка «Применить повороты и масштаб»." % _fv(o["scale"]), name)
        if not all(abs(x) < 0.01 for x in o["rot"]):
            add("ERROR", "Поворот %s°, нужен 0: кнопка «Применить повороты и масштаб»." % _fv(o["rot"]), name)
        if not _is_mesh(o):
            continue
        lo, hi = o["bmin"], o["bmax"]
        if p[0] == "block":
            if not all(_near(lo[i], 0.0) for i in range(3)):
                add("ERROR", "Origin блока должен лежать в минимальном углу габарита; сейчас min габарита = %s. Кнопка «Origin по правилу»." % _fv(lo), name)
        elif p[0] == "detail":
            cx, cz = (lo[0] + hi[0]) / 2.0, (lo[2] + hi[2]) / 2.0
            if not (_near(cx, 0.0) and _near(cz, 0.0) and _near(hi[1], 0.0)):
                add("ERROR", "Origin детали: центр по X и Z, задняя грань на Y = 0, тело уходит в -Y. Сейчас центр X %s, Z %s, макс Y %s. Кнопка «Origin по правилу»." % (_f(cx), _f(cz), _f(hi[1])), name)
    return add.items


# ---- шаг 4

def step_grid(snap):
    add = _Items()
    for o, p in _elements(snap, ("block",)):
        d = _dims(o)
        bad = [("XYZ"[i], d[i]) for i in range(3) if not _on_grid(d[i])]
        if bad:
            add("ERROR", "Размер %s не кратен модулю %s: %s." % (_fv(d), MODULE, ", ".join("%s = %s" % (a, _f(v)) for a, v in bad)), o["name"])
    for o, p in _elements(snap, ("detail",)):
        d = _dims(o)
        if max(d) > 4.0:
            add("WARN", "Деталь крупнее 4 ю по одной из осей %s: не слишком ли велика для окна, двери или трубы?" % _fv(d), o["name"])
        if min(d) <= 0.0:
            add("ERROR", "Деталь с нулевым размером %s." % _fv(d), o["name"])
    return add.items


# ---- шаг 5

def step_joins(snap):
    add = _Items()
    blocks = _elements(snap, ("block",))
    wall = [(o, p) for o, p in blocks if p[3] == "wall"]
    found = [(o, p) for o, p in blocks if p[3] == "found"]
    if wall:
        heights = {}
        for o, p in wall:
            heights.setdefault(round(_dims(o)[2] / GRID_TOL), []).append(o["name"])
        if len(heights) > 1:
            txt = "; ".join("%s: %s" % (_f(k * GRID_TOL), ", ".join(v)) for k, v in sorted(heights.items()))
            add("ERROR", "Высота стеновых блоков разная (%s). Высота этажа одна на стиль." % txt)
    spans = [(o, p) for o, p in wall if "span" in p[1]]
    corners = [(o, p) for o, p in wall if "corner" in p[1]]
    thick = {}
    for o, p in spans:
        thick.setdefault(round(_dims(o)[1] / GRID_TOL), []).append(o["name"])
    if len(thick) > 1:
        add("ERROR", "Толщина стеновых блоков между углов разная (%s). Стена одной толщины." % "; ".join("%s: %s" % (_f(k * GRID_TOL), ", ".join(v)) for k, v in sorted(thick.items())))
    wall_t = (min(thick) * GRID_TOL) if thick else None
    for o, p in corners:
        d = _dims(o)
        if wall_t is not None and (d[0] < wall_t - GRID_TOL or d[1] < wall_t - GRID_TOL):
            add("ERROR", "Угловой блок %s тоньше стены (%s): стена не сядет на угол." % (_fv(d), _f(wall_t)), o["name"])
    if wall_t is not None:
        for o, p in found:
            if "span" in p[1] and _dims(o)[1] < wall_t - GRID_TOL:
                add("WARN", "Фундамент между углов (толщина %s) уже стены (%s): стена будет выступать." % (_f(_dims(o)[1]), _f(wall_t)), o["name"])
        for o, p in found:
            if "corner" in p[1]:
                for oc, pc in corners:
                    dc, df = _dims(oc), _dims(o)
                    if df[0] < dc[0] - GRID_TOL or df[1] < dc[1] - GRID_TOL:
                        add("WARN", "Угол фундамента %s меньше углового блока стены %s (%s)." % (_fv(df), oc["name"], _fv(dc)), o["name"])
                        break
    widths = sorted({round(_dims(o)[0], 3) for o, p in spans})
    if widths:
        add("INFO", "Ширины блоков между углов: %s ю. Раскладка складывает стену из них." % ", ".join(_f(w) for w in widths))
    return add.items


# ---- шаг 6

def _slot_wh(o):
    pr = o.get("props", {})
    w, h = pr.get("w"), pr.get("h")
    ok = all(isinstance(v, (int, float)) and not isinstance(v, bool) and v > 0 for v in (w, h))
    return (float(w), float(h)) if ok else None


def step_slots(snap):
    add = _Items()
    by = {o["name"]: o for o in snap["objects"]}
    slots_by_type = {}
    for o in snap["objects"]:
        p = parse_role(o.get("role"))
        if p is None or p[0] != "slot":
            continue
        name, typ = o["name"], p[3]
        wh = _slot_wh(o)
        if wh is None:
            add("ERROR", "У слота нет размеров: Custom Property w и h (ширина и высота проёма, ю). Кнопка «Записать размер слота».", name)
        else:
            slots_by_type.setdefault(typ, []).append(wh)
            for v, nm in ((wh[0], "w"), (wh[1], "h")):
                k = round(v / SLOT_STEP)
                if abs(v - k * SLOT_STEP) > 1e-4:
                    add("WARN", "Слот %s = %s не кратен %s ю." % (nm, _f(v), SLOT_STEP), name)
        par = by.get(o.get("parent"))
        pp = parse_role(par.get("role")) if par else None
        if pp is None or pp[0] != "block":
            continue
        if typ in ("window", "door") and pp[3] != "wall":
            add("ERROR", "Слот %s стоит на блоке сегмента '%s': окна и двери только на стеновых блоках." % (typ, pp[3]), name)
        if typ == "chimney" and pp[3] != "roof":
            add("ERROR", "Слот chimney стоит на блоке сегмента '%s': труба только на блоках крыши." % pp[3], name)
        if typ == "door" and "_low" not in pp[1]:
            add("WARN", "Слот двери на блоке '%s': дверь обычно на нижнем этаже (_low)." % pp[1], name)
        if _is_mesh(par) and wh is not None:
            pl = o.get("ploc", (0.0, 0.0, 0.0))
            d = _dims(par)
            x0, x1, z0, z1 = pl[0] - wh[0] / 2.0, pl[0] + wh[0] / 2.0, pl[2] - wh[1] / 2.0, pl[2] + wh[1] / 2.0
            if x0 < -GRID_TOL or x1 > d[0] + GRID_TOL or z0 < -GRID_TOL or z1 > d[2] + GRID_TOL:
                add("ERROR", "Проём %s x %s с центром %s выходит за габарит блока %s." % (_f(wh[0]), _f(wh[1]), _fv(pl), _fv(d)), name)
            if not _near(pl[1], 0.0):
                add("WARN", "Слот на Y = %s: центр проёма лежит на наружной грани стены (Y = 0)." % _f(pl[1]), name)
    # детали против слотов
    present_det = set()
    for o, p in _elements(snap, ("detail",)):
        typ = p[3]
        present_det.add(typ)
        d = _dims(o)
        slots = slots_by_type.get(typ, [])
        if not slots:
            add("INFO", "Для детали типа %s нет ни одного слота: она не будет ставиться (нужен slot_%s в блоке)." % (typ, typ) if typ in SLOT_TYPES else "Деталь %s ставится по правилам раскладки (слота нет)." % typ, o["name"])
            continue
        if not any(abs(d[0] - w) <= DETAIL_SLOT_TOL and abs(d[2] - h) <= DETAIL_SLOT_TOL for w, h in slots):
            add("WARN", "Размер детали %s x %s не подходит ни к одному слоту типа %s (%s) с допуском %s ю." % (_f(d[0]), _f(d[2]), typ, ", ".join("%sx%s" % (_f(w), _f(h)) for w, h in slots), DETAIL_SLOT_TOL), o["name"])
    for typ in slots_by_type:
        if typ not in present_det:
            add("WARN", "Есть слоты %s, но нет детали det_%s_<N>: проём закроет процедурная замена." % (typ, typ))
    return add.items


# ---- шаг 7

def mat_group(name):
    """Группа покраски по имени материала: wall, roof, plinth, trim, glass или None"""
    for g, prefix, _ in MAT_GROUPS:
        if name.startswith(prefix):
            return g
    return None


def step_materials(snap):
    add = _Items()
    total = 0
    used = set()
    for o in snap["objects"]:
        if not _is_mesh(o):
            continue
        p = parse_role(o.get("role"))
        name = o["name"]
        mats = o.get("mats", [])
        if p is not None and p[0] in ("block", "detail"):
            if not mats:
                add("ERROR", "У меша нет материала: в игре не будет ни цвета, ни зоны покраски.", name)
            if o.get("mods", 0):
                add("INFO", "Модификаторов: %d. Экспорт их применяет (Apply Modifiers), в пакет уходит результат." % o["mods"], name)
            if o.get("anim"):
                add("WARN", "У блока есть анимация: в пакете она не нужна.", name)
            tris = o.get("tris", 0)
            total += tris
            warn, err = (TRI_BLOCK_WARN, TRI_BLOCK_ERROR) if p[0] == "block" else (TRI_DETAIL_WARN, TRI_DETAIL_ERROR)
            if tris > err:
                add("ERROR", "Треугольников %d, предел %d." % (tris, err), name)
            elif tris > warn:
                add("WARN", "Треугольников %d, бюджет %d." % (tris, warn), name)
            if any(m.get("image") for m in mats) and o.get("uv", 0) == 0:
                add("ERROR", "У материала есть текстура, но у меша нет UV.", name)
        for m in mats:
            mn = m["name"]
            if not m.get("principled"):
                add("ERROR", "Материал '%s' не Principled BSDF: glTF и покраска ждут Principled." % mn, name)
            if DUP_SUFFIX.search(mn) or " " in mn:
                add("WARN", "Имя материала '%s' с хвостом .001 или пробелом." % mn, name)
            g = mat_group(mn)
            if g is None:
                add("WARN", "Материал '%s' не входит ни в одну из пяти групп (paint_wall, paint_roof, paint_plinth, trim_, glass_): в игре попадёт в группу trim и не будет красится." % mn, name)
            else:
                used.add(g)
    if total > TRI_PACK_ERROR:
        add("ERROR", "Треугольников в пакете %d, предел %d." % (total, TRI_PACK_ERROR))
    elif total > TRI_PACK_WARN:
        add("WARN", "Треугольников в пакете %d, бюджет %d." % (total, TRI_PACK_WARN))
    if total:
        add("INFO", "Треугольников в пакете: %d." % total)
    if used:
        absent = [t for g, _, t in MAT_GROUPS if g not in used]
        if absent:
            add("INFO", "Группы материалов, которых нет в пакете: %s." % ", ".join(absent))
    return add.items


STEP_FUNCS = {1: step_structure, 2: step_names, 3: step_transforms, 4: step_grid, 5: step_joins, 6: step_slots, 7: step_materials}


def run_steps(snap, only=None):
    """{шаг: [(уровень, текст, узел)]}. only: один номер шага или None (все семь)"""
    nums = [only] if only else [s[0] for s in STEPS]
    return {n: STEP_FUNCS[n](snap) for n in nums}


def check_pack(snap):
    """Плоский список [(уровень, текст, узел)] по всем шагам; тексты с узлом дополняются «(узел 'имя')» только в отчёте"""
    out = []
    for n, items in run_steps(snap).items():
        out += items
    return out


def summarize(items):
    e = sum(1 for lv, _, _ in items if lv == "ERROR")
    w = sum(1 for lv, _, _ in items if lv == "WARN")
    i = sum(1 for lv, _, _ in items if lv == "INFO")
    return e, w, i


def _line(lv, tx, node):
    return "[%s] %s%s" % (lv, tx, (" (узел '%s')" % node) if node else "")


def format_report(items):
    order = {"ERROR": 0, "WARN": 1, "INFO": 2}
    lines = [_line(lv, tx, nd) for lv, tx, nd in sorted(items, key=lambda x: order[x[0]])]
    e, w, i = summarize(items)
    lines.append("")
    lines.append("Итог: ERROR %d, WARN %d, INFO %d" % (e, w, i))
    return "\n".join(lines)


def format_steps_report(results):
    """Отчёт по шагам: заголовок шага и его строки"""
    titles = {s[0]: s[1] for s in STEPS}
    out, flat = [], []
    for n in sorted(results):
        items = results[n]
        e, w, i = summarize(items)
        out.append("== Шаг %d. %s: ERROR %d, WARN %d, INFO %d ==" % (n, titles[n], e, w, i))
        order = {"ERROR": 0, "WARN": 1, "INFO": 2}
        for lv, tx, nd in sorted(items, key=lambda x: order[x[0]]):
            out.append(_line(lv, tx, nd))
        flat += items
    e, w, i = summarize(flat)
    out.append("")
    out.append("Итог: ERROR %d, WARN %d, INFO %d" % (e, w, i))
    return "\n".join(out)


# ---------------------------------------------------------------- эталон (данные; по ним строится сцена в Blender и снимок для тестов)

def ref_blueprint(floor_h=3.0, wall_t=0.5):
    """Эталонный пакет: список частей {role, bmin, bmax, mats, slots}. Все правила шагов 1..7 он проходит без ERROR и WARN.
    Блок: origin в минимальном углу габарита. Деталь: центр по X и Z, задняя грань на Y = 0, тело в -Y"""
    corner = max(2.0 * wall_t, MODULE)
    found_h = MODULE
    span_w = 2.0
    parts = [
        {"role": "blk_found_corner", "bmin": (0, 0, 0), "bmax": (corner, corner, found_h), "mats": ["paint_plinth"]},
        {"role": "blk_found_span", "bmin": (0, 0, 0), "bmax": (span_w, wall_t, found_h), "mats": ["paint_plinth"]},
        {"role": "blk_wall_corner_low", "bmin": (0, 0, 0), "bmax": (corner, corner, floor_h), "mats": ["paint_wall"]},
        {"role": "blk_wall_span_low", "bmin": (0, 0, 0), "bmax": (span_w, wall_t, floor_h), "mats": ["paint_wall"],
         "slots": [{"role": "slot_window", "ploc": (span_w / 2.0, 0.0, floor_h / 2.0), "w": 1.0, "h": 1.2}]},
        {"role": "blk_wall_corner_up", "bmin": (0, 0, 0), "bmax": (corner, corner, floor_h), "mats": ["paint_wall"]},
        {"role": "blk_roof_slope", "bmin": (0, 0, 0), "bmax": (span_w, 3.0, 1.5), "mats": ["paint_roof"]},
        {"role": "det_window_1", "bmin": (-0.6, -0.1, -0.7), "bmax": (0.6, 0.0, 0.7), "mats": ["trim_frame", "glass_window"], "tris": 24},
    ]
    return parts


REF_MATERIALS = {   # имя -> (цвет RGBA)
    "paint_wall": (0.80, 0.72, 0.60, 1.0),
    "paint_roof": (0.45, 0.20, 0.15, 1.0),
    "paint_plinth": (0.45, 0.45, 0.45, 1.0),
    "trim_frame": (0.92, 0.92, 0.90, 1.0),
    "glass_window": (0.55, 0.70, 0.85, 0.5),
}


def blueprint_snapshot(floor_h=3.0, wall_t=0.5, style="brick"):
    """Снимок сцены «рабочая коллекция с эталонными блоками», как его собрал бы snapshot(): для проверки правил без Blender"""
    objs = [{"name": "pack_root", "type": "EMPTY", "parent": None, "role": ROLE_PACK, "props": {"role": ROLE_PACK, "style": style, "module": MODULE},
             "loc": (0.0, 0.0, 0.0), "rot": (0.0, 0.0, 0.0), "scale": (1.0, 1.0, 1.0), "ploc": (0.0, 0.0, 0.0),
             "bmin": None, "bmax": None, "tris": 0, "mats": [], "uv": 0, "mods": 0, "anim": False}]
    x = 0.0
    for part in ref_blueprint(floor_h, wall_t):
        lo, hi = part["bmin"], part["bmax"]
        width = hi[0] - lo[0]
        objs.append({"name": part["role"], "type": "MESH", "parent": "pack_root", "role": part["role"], "props": {"role": part["role"]},
                     "loc": (x + (width / 2.0 if part["role"].startswith("det_") else 0.0), 0.0, 0.0), "rot": (0.0, 0.0, 0.0), "scale": (1.0, 1.0, 1.0),
                     "ploc": (x, 0.0, 0.0), "bmin": tuple(float(v) for v in lo), "bmax": tuple(float(v) for v in hi),
                     "tris": part.get("tris", 12), "mats": [{"name": m, "principled": True, "image": False} for m in part["mats"]],
                     "uv": 1, "mods": 0, "anim": False})
        for s in part.get("slots", []):
            objs.append({"name": s["role"], "type": "EMPTY", "parent": part["role"], "role": s["role"], "props": {"role": s["role"], "w": s["w"], "h": s["h"]},
                         "loc": (x + s["ploc"][0], s["ploc"][1], s["ploc"][2]), "rot": (0.0, 0.0, 0.0), "scale": (1.0, 1.0, 1.0), "ploc": tuple(s["ploc"]),
                         "bmin": None, "bmax": None, "tris": 0, "mats": [], "uv": 0, "mods": 0, "anim": False})
        x += width + 1.0
    return {"unit_scale": UNIT, "unit_system": "METRIC", "objects": objs}


# ---------------------------------------------------------------- проверка готового .glb (без bpy)

def read_glb_nodes(path):
    """[(имя узла, extras)] из JSON-блока .glb; ValueError, если файл не glb"""
    with open(path, "rb") as f:
        head = f.read(12)
        if len(head) < 12 or head[:4] != b"glTF":
            raise ValueError("не glb: нет сигнатуры glTF")
        ln, kind = struct.unpack("<II", f.read(8))
        if kind != 0x4E4F534A:
            raise ValueError("первый блок glb не JSON")
        data = json.loads(f.read(ln).decode("utf-8"))
    return [(n.get("name", ""), n.get("extras") or {}) for n in data.get("nodes", [])]


def verify_glb(nodes, expected_roles):
    """Сверка ролей: expected_roles множество ролей из сцены. [(уровень, текст, None)]"""
    got = {}
    for name, ex in nodes:
        r = ex.get("role") if isinstance(ex, dict) else None
        if isinstance(r, str):
            got[r] = name
    items = []
    for r in sorted(expected_roles):
        if r not in got:
            items.append(("ERROR", "Роль '%s' не дошла до файла: нет узла с extras.role. Включите Custom Properties в экспорте." % r, None))
    for r in sorted(got):
        if r not in expected_roles:
            items.append(("WARN", "В файле роль '%s' (узел '%s'), которой не было в проверенной сцене." % (r, got[r]), None))
    items.append(("INFO", "В файле узлов: %d, из них с ролью: %d." % (len(nodes), len(got)), None))
    return items


def resolve_export_path(raw, out_dir, style):
    """Путь .glb из поля панели (без bpy). Пусто: <out_dir>/<style>/<style>.glb. Папка или путь без .glb: <папка>/<имя папки>.glb"""
    raw = (raw or "").strip()
    if not raw:
        return str(Path(out_dir) / style / (style + ".glb"))
    p = Path(raw)
    if p.suffix.lower() == ".glb":
        return str(p)
    if str(p.parent) in ("", "."):
        return str(Path(out_dir) / p.name / (p.name + ".glb"))
    return str(p / (p.name + ".glb"))


# ---------------------------------------------------------------- Blender: снимок сцены, помощники

DEFAULT_OUT_DIR = r"D:\Godot\ec-project\data\buildings\packs"
REF_COLLECTION = "EC_REF_Building"
REF_PREFIX = "ref_"
WORK_COLLECTION = "EC_Pack"
ROOT_NAME = "pack_root"
REPORT_TEXT = "EC_building_report"
CATEGORY = "EC Building"

ROLE_PRESETS = (
    [(ROLE_PACK, "bld_pack: корень пакета", "Корень пакета (Empty). Свойства: style (id стиля), module = 0.5. В начале координат, без поворота.")]
    + [(r, "%s: %s" % (r, v[1]), v[2]) for r, v in BLOCK_ROLES.items()]
    + [("det_window", "det_window_<N>: окно", "Деталь окна: ставится в слот slot_window. Номер N в поле «Номер или вариант». Origin: центр по X и Z, задняя грань на Y = 0."),
       ("det_door", "det_door_<N>: дверь", "Деталь двери: ставится в слот slot_door. Origin как у окна."),
       ("det_chimney", "det_chimney_<N>: труба", "Деталь трубы: ставится в слот slot_chimney блока крыши."),
       ("det_shutter", "det_shutter_<N>: ставни", "Деталь ставней: ставится рядом с окном. Origin как у окна."),
       ("slot_window", "slot_window: место окна", "Пустышка в блоке стены. Центр проёма на наружной грани (Y = 0). Размеры: w и h."),
       ("slot_door", "slot_door: место двери", "Пустышка в блоке нижнего этажа. Размеры: w и h."),
       ("slot_chimney", "slot_chimney: место трубы", "Пустышка в блоке крыши. Размеры: w и h.")]
)

LAST = {"title": "", "text": "", "lines": [], "steps": {}, "counts": {}}


def role_of(obj):
    r = obj.get("role")
    return r if isinstance(r, str) else None


def _in_ref(obj):
    cols = [c.name for c in obj.users_collection]
    return bool(cols) and all(c.startswith(REF_COLLECTION) for c in cols)


def depsgraph():
    return bpy.context.evaluated_depsgraph_get()


def tri_count(obj):
    if obj.type != "MESH":
        return 0
    ev = obj.evaluated_get(depsgraph())
    me = ev.to_mesh()
    try:
        me.calc_loop_triangles()
        return len(me.loop_triangles)
    finally:
        ev.to_mesh_clear()


def _mat_info(mat):
    nodes = list(mat.node_tree.nodes) if (mat.use_nodes and mat.node_tree) else []
    return {"name": mat.name, "principled": any(n.type == "BSDF_PRINCIPLED" for n in nodes), "image": any(n.type == "TEX_IMAGE" for n in nodes)}


def _py(v):
    """Custom Property в обычные типы Python"""
    if isinstance(v, (int, float, str, bool)) or v is None:
        return v
    try:
        return v.to_dict()
    except AttributeError:
        pass
    try:
        return list(v)
    except TypeError:
        return str(v)


def snapshot(scene):
    objs = []
    for o in scene.objects:
        if _in_ref(o):
            continue
        loc, rot, sc = o.matrix_world.decompose()
        eul = rot.to_euler()
        if o.parent is not None:
            pl = (o.parent.matrix_world.inverted() @ o.matrix_world).translation
        else:
            pl = loc
        d = {"name": o.name, "type": o.type, "parent": o.parent.name if o.parent else None, "role": role_of(o),
             "props": {k: _py(o[k]) for k in o.keys() if not k.startswith("_")},
             "loc": tuple(loc), "rot": tuple(math.degrees(a) for a in eul), "scale": tuple(sc), "ploc": tuple(pl),
             "bmin": None, "bmax": None, "tris": 0, "mats": [], "uv": 0, "mods": len(o.modifiers), "anim": bool(o.animation_data and o.animation_data.action)}
        if o.type == "MESH":
            ev = o.evaluated_get(depsgraph())
            bb = [tuple(c) for c in ev.bound_box]
            d["bmin"] = tuple(min(p[i] for p in bb) for i in range(3))
            d["bmax"] = tuple(max(p[i] for p in bb) for i in range(3))
            d["tris"] = tri_count(o)
            d["mats"] = [_mat_info(s.material) for s in o.material_slots if s.material is not None]
            d["uv"] = len(o.data.uv_layers)
        objs.append(d)
    us = scene.unit_settings
    return {"unit_scale": us.scale_length, "unit_system": us.system, "objects": objs}


def write_text(name, text):
    t = bpy.data.texts.get(name) or bpy.data.texts.new(name)
    t.clear()
    t.write(text)


def wrap_text(text, width):
    import textwrap
    return textwrap.wrap(text, width=max(20, int(width)), break_long_words=True, break_on_hyphens=False) or [""]


def copy_to_clipboard(text):
    try:
        wm = bpy.context.window_manager
        wm.clipboard = text
        return wm.clipboard != ""
    except Exception:
        return False


def open_text_window(block_name):
    txt = bpy.data.texts.get(block_name)
    if txt is None:
        return False
    try:
        wm = bpy.context.window_manager
        before = set(wm.windows)
        bpy.ops.wm.window_new()
        new = [w for w in wm.windows if w not in before]
        if not new:
            return False
        area = new[0].screen.areas[0]
        area.type = "TEXT_EDITOR"
        space = area.spaces.active
        space.text = txt
        try:
            space.show_word_wrap = True
        except AttributeError:
            pass
        return True
    except Exception:
        return False


def draw_wrapped(layout, level, text, width):
    icon = {"ERROR": "ERROR", "WARN": "QUESTION", "INFO": "INFO"}.get(level, "NONE")
    col = layout.column(align=True)
    col.scale_y = 0.85
    col.alert = level == "ERROR"
    for k, part in enumerate(wrap_text(text, width)):
        col.label(text=part, icon=icon if k == 0 else "BLANK1")


def store_results(results, title):
    """Кладёт результаты шагов в LAST для панели; возвращает текст отчёта"""
    for n, items in results.items():
        LAST["steps"][n] = [(lv, _line_text(tx, nd)) for lv, tx, nd in items]
        LAST["counts"][n] = summarize(items)
    text = format_steps_report(results)
    LAST["title"], LAST["text"] = title, text
    flat = []
    for n in sorted(LAST["steps"]):
        flat += LAST["steps"][n]
    LAST["lines"][:] = flat
    write_text(REPORT_TEXT, text)
    return text


def _line_text(tx, nd):
    return "%s (%s)" % (tx, nd) if nd else tx


def find_root(scene):
    roots = [o for o in scene.objects if role_of(o) == ROLE_PACK and not _in_ref(o)]
    return roots[0] if len(roots) == 1 else None


def _unique_object_name(base):
    if base not in bpy.data.objects:
        return base
    k = 2
    while "%s_%d" % (base, k) in bpy.data.objects:
        k += 1
    return "%s_%d" % (base, k)


def export_params(op, **wanted):
    """Оставляет только те параметры, которые есть у оператора в этой версии Blender"""
    names = {p.identifier for p in op.get_rna_type().properties}
    return {k: v for k, v in wanted.items() if k in names}


def do_export(scene, filepath):
    """Проверка, экспорт корня пакета с потомками и сверка ролей в готовом файле. Ошибки проверки экспорт не останавливают.
    Возвращает (ok, сообщение, отчёт, число ERROR); ok = False, только если сам экспорт Blender не удался"""
    results = run_steps(snapshot(scene))
    items = [it for n in sorted(results) for it in results[n]]
    n_err = summarize(items)[0]
    root = find_root(scene)
    if root is None:
        return False, "Экспорт не выполнен: нужен ровно один корень пакета (role = %s)." % ROLE_PACK, format_steps_report(results), n_err
    take = [root] + list(root.children_recursive)
    view = bpy.context.view_layer
    prev_sel = [o for o in scene.objects if o.select_get()]
    prev_act = view.objects.active
    for o in scene.objects:
        o.select_set(False)
    for o in take:
        try:
            o.select_set(True)
        except RuntimeError:
            pass
    view.objects.active = root
    os.makedirs(os.path.dirname(filepath) or ".", exist_ok=True)
    wanted = dict(
        filepath=filepath, export_format="GLB", use_selection=True, export_apply=True, export_extras=True,
        export_cameras=False, export_lights=False, export_yup=True, export_animations=False, export_skins=False, export_morph=False,
        export_draco_mesh_compression_enable=False, export_texcoords=True, export_normals=True, export_materials="EXPORT",
        export_image_format="AUTO", export_attributes=False, export_colors=True,
    )
    try:
        kw = export_params(bpy.ops.export_scene.gltf, **wanted, export_vertex_color="ACTIVE")
        try:
            bpy.ops.export_scene.gltf(**kw)
        except TypeError:
            bpy.ops.export_scene.gltf(**export_params(bpy.ops.export_scene.gltf, **wanted))
    finally:
        for o in scene.objects:
            o.select_set(False)
        for o in prev_sel:
            try:
                o.select_set(True)
            except RuntimeError:
                pass
        view.objects.active = prev_act
    report = format_steps_report(results)
    expected = {role_of(o) for o in take if parse_role(role_of(o))}
    try:
        gitems = verify_glb(read_glb_nodes(filepath), expected)
    except (OSError, ValueError) as e:
        gitems = [("ERROR", "Готовый файл не прочитан: %s" % e, None)]
    report += "\n\n=== Проверка готового файла (роли в extras) ===\n" + format_report(gitems)
    n_err += summarize(gitems)[0]
    if n_err:
        return True, "Экспортировано С ОШИБКАМИ (ERROR %d): %s" % (n_err, filepath), report, n_err
    return True, "Экспортировано: %s" % filepath, report, 0


# ---- эталон и рабочая коллекция в сцене

def get_material(name, color):
    mat = bpy.data.materials.get(name)
    if mat is None:
        mat = bpy.data.materials.new(name)
        try:
            mat.use_nodes = True
        except Exception:
            pass
        nodes = mat.node_tree.nodes if mat.node_tree else []
        for n in nodes:
            if n.type == "BSDF_PRINCIPLED":
                n.inputs["Base Color"].default_value = color
                if color[3] < 1.0:
                    n.inputs["Alpha"].default_value = color[3]
        mat.diffuse_color = color
        if color[3] < 1.0:
            try:
                mat.blend_method = "BLEND"
            except Exception:
                pass
    return mat


def _box_mesh(name, parts):
    """Меш из коробок [(lo, hi, индекс материала)] без bmesh.ops: прямые вершины и грани, нормали наружу"""
    verts, faces, mats = [], [], []
    for lo, hi, mi in parts:
        x0, y0, z0 = lo
        x1, y1, z1 = hi
        base = len(verts)
        verts += [(x0, y0, z0), (x1, y0, z0), (x1, y1, z0), (x0, y1, z0), (x0, y0, z1), (x1, y0, z1), (x1, y1, z1), (x0, y1, z1)]
        for f in ((0, 3, 2, 1), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)):
            faces.append(tuple(base + i for i in f))
            mats.append(mi)
    me = bpy.data.meshes.new(name)
    me.from_pydata(verts, [], faces)
    me.update()
    for p, mi in zip(me.polygons, mats):
        p.material_index = mi
    # простая развёртка: UV1 по проекции грани на её плоскость
    uv = me.uv_layers.new(name="UVMap")
    for p in me.polygons:
        n = p.normal
        ax = max(range(3), key=lambda i: abs(n[i]))
        pair = [i for i in range(3) if i != ax]
        for li in p.loop_indices:
            co = me.vertices[me.loops[li].vertex_index].co
            uv.data[li].uv = (co[pair[0]], co[pair[1]])
    return me


def _new_empty(name, role, display="PLAIN_AXES", size=0.4):
    o = bpy.data.objects.new(name, None)
    o.empty_display_type = display
    o.empty_display_size = size
    o["role"] = role
    return o


def make_reference(scene, floor_h, wall_t):
    """Коллекция EC_REF_Building: блоки по линии вдоль X, слот у блока стены. Старый эталон заменяется"""
    coll = bpy.data.collections.get(REF_COLLECTION)
    if coll is None:
        coll = bpy.data.collections.new(REF_COLLECTION)
        scene.collection.children.link(coll)
    for o in sorted(list(coll.objects), key=lambda x: 0 if x.parent else 1):   # сначала дети (слоты), потом блоки; чужие объекты не трогаем
        data = o.data
        bpy.data.objects.remove(o, do_unlink=True)
        if data is not None and getattr(data, "users", 1) == 0:
            bpy.data.meshes.remove(data)
    mats = {n: get_material(n, c) for n, c in REF_MATERIALS.items()}
    x = 0.0
    for part in ref_blueprint(floor_h, wall_t):
        role, lo, hi = part["role"], part["bmin"], part["bmax"]
        if role.startswith("det_window"):   # рама и стекло в одном меше, два материала
            frame = ((lo[0], lo[1] + 0.02, lo[2]), hi, 0)   # рама на задней части, стекло тонкой плёнкой спереди
            glass = ((lo[0] + 0.1, lo[1], lo[2] + 0.1), (hi[0] - 0.1, lo[1] + 0.02, hi[2] - 0.1), 1)
            me = _box_mesh(REF_PREFIX + role, [frame, glass])
        else:
            me = _box_mesh(REF_PREFIX + role, [(lo, hi, 0)])
        for mname in part["mats"]:
            me.materials.append(mats[mname])
        o = bpy.data.objects.new(REF_PREFIX + role, me)
        o["role"] = role
        coll.objects.link(o)
        width = hi[0] - lo[0]
        o.location = (x + (width / 2.0 if role.startswith("det_") else 0.0), 0.0, 0.0)
        for s in part.get("slots", []):
            e = _new_empty(REF_PREFIX + s["role"], s["role"], "CUBE", 0.15)
            e["w"], e["h"] = s["w"], s["h"]
            coll.objects.link(e)
            e.parent = o
            e.location = s["ploc"]
        x += width + 1.0
    return coll


def ensure_work(scene, style):
    """Рабочая коллекция EC_Pack и корень пакета pack_root. Возвращает корень"""
    coll = bpy.data.collections.get(WORK_COLLECTION)
    if coll is None:
        coll = bpy.data.collections.new(WORK_COLLECTION)
        scene.collection.children.link(coll)
    existing = [o for o in scene.objects if role_of(o) == ROLE_PACK and not _in_ref(o)]
    root = existing[0] if existing else None
    if root is None:
        root = _new_empty(_unique_object_name(ROOT_NAME), ROLE_PACK, "ARROWS", 1.0)
        coll.objects.link(root)
    root["style"] = style
    root["module"] = MODULE
    return root


def next_free_x(root):
    """Правая граница уже стоящих детей корня (по X), чтобы копии не легли друг на друга"""
    x = 0.0
    for c in root.children:
        if c.type == "MESH":
            hi = max(v[0] for v in c.bound_box)
            x = max(x, c.location.x + hi)
    return x + (1.0 if root.children else 0.0)


def _role_taken(root, role):
    return any(role_of(c) == role for c in root.children)


def free_role(root, role):
    """Если роль занята: блоку следующий вариант _vN, детали следующий номер"""
    p = parse_role(role)
    if p is None or not _role_taken(root, role):
        return role
    n = 2
    if p[0] == "block":
        while _role_taken(root, "%s_v%d" % (p[1], n)):
            n += 1
        return "%s_v%d" % (p[1], n)
    if p[0] == "detail":
        n = p[2] + 1
        while _role_taken(root, "%s_%d" % (p[1], n)):
            n += 1
        return "%s_%d" % (p[1], n)
    return role


def copy_ref_to_work(scene, objs, style):
    """Копирует блоки и детали эталона (с их слотами) в рабочую коллекцию. Данные меша копируются: правка копии эталон не трогает"""
    root = ensure_work(scene, style)
    coll = bpy.data.collections.get(WORK_COLLECTION)
    made = []
    x = next_free_x(root)
    top = []
    for o in objs:
        t = o.parent if (role_of(o) and parse_role(role_of(o)) and parse_role(role_of(o))[0] == "slot" and o.parent) else o
        if t not in top:
            top.append(t)
    for src in top:
        role = role_of(src)
        p = parse_role(role)
        if p is None or p[0] not in ("block", "detail") or src.type != "MESH":
            continue
        role = free_role(root, role)
        new = src.copy()
        new.data = src.data.copy()
        new.name = _unique_object_name(role)
        new["role"] = role
        coll.objects.link(new)
        new.parent = root
        w = max(v[0] for v in new.bound_box) - min(v[0] for v in new.bound_box)
        new.location = (x + (w / 2.0 if p[0] == "detail" else 0.0), 0.0, 0.0)
        for ch in src.children:
            cp = parse_role(role_of(ch))
            if cp is None or cp[0] != "slot":
                continue
            cc = ch.copy()
            cc.name = _unique_object_name(cp[1])
            coll.objects.link(cc)
            cc.parent = new
            cc.location = ch.location
        x += w + 1.0
        made.append(new)
    return root, made


# ---- правка выбранного

def selected_pack_objects(context):
    return [o for o in context.selected_objects if not _in_ref(o)]


def prepare_transforms(scene, objs):
    """Применяет поворот и масштаб выбранным мешам; дети (слоты) сохраняют своё место в мире. Возвращает список проблем"""
    view = bpy.context.view_layer
    prev_sel = [o for o in scene.objects if o.select_get()]
    prev_act = view.objects.active
    problems = []
    for o in objs:
        if o.type != "MESH":
            continue
        saved = [(c, c.matrix_world.copy()) for c in o.children]
        for x in scene.objects:
            x.select_set(False)
        o.select_set(True)
        view.objects.active = o
        try:
            if o.data.users > 1:
                o.data = o.data.copy()
            bpy.ops.object.transform_apply(location=False, rotation=True, scale=True)
        except RuntimeError as e:
            problems.append("%s: %s" % (o.name, e))
        view.update()
        for c, m in saved:
            c.matrix_world = m
    for o in scene.objects:
        o.select_set(False)
    for o in prev_sel:
        o.select_set(True)
    view.objects.active = prev_act
    return problems


def fix_origin(obj):
    """Origin по правилу роли: блок в минимальный угол габарита, деталь в центр X и Z задней грани. Возвращает текст проблемы или None"""
    from mathutils import Matrix, Vector
    p = parse_role(role_of(obj))
    if p is None or p[0] not in ("block", "detail") or obj.type != "MESH":
        return "нет роли блока или детали"
    if not all(abs(a) < 0.01 for a in obj.rotation_euler) or not all(abs(s - 1.0) < 1e-4 for s in obj.scale):
        return "сначала примените повороты и масштаб"
    if obj.data.users > 1:
        obj.data = obj.data.copy()
    lo = Vector((min(v[i] for v in obj.bound_box) for i in range(3)))
    hi = Vector((max(v[i] for v in obj.bound_box) for i in range(3)))
    d = lo.copy() if p[0] == "block" else Vector(((lo[0] + hi[0]) / 2.0, hi[1], (lo[2] + hi[2]) / 2.0))
    if d.length < 1e-6:
        return None
    saved = [(c, c.matrix_world.copy()) for c in obj.children]
    obj.data.transform(Matrix.Translation(-d))
    obj.data.update()
    mw = obj.matrix_world.copy()
    mw.translation = mw.translation + mw.to_3x3() @ d
    obj.matrix_world = mw
    bpy.context.view_layer.update()
    for c, m in saved:
        c.matrix_world = m
    return None


# ---------------------------------------------------------------- Blender: свойства, операторы, панель

if bpy is not None:
    from bpy.props import BoolProperty, EnumProperty, FloatProperty, IntProperty, PointerProperty, StringProperty

    class ECBuildSettings(bpy.types.PropertyGroup):
        style_id: StringProperty(name="Id стиля", description="Идентификатор стиля: a-z, 0-9, _ (brick, timber). Станет свойством style корня и именем файла пакета <стиль>.glb", default="brick")
        out_dir: StringProperty(name="Папка пакетов", description="Куда экспортировать: <папка>/<стиль>/<стиль>.glb (каталог data/buildings/packs репозитория)", subtype="DIR_PATH", default=DEFAULT_OUT_DIR)
        export_path: StringProperty(name="Файл .glb", description="Пусто: <Папка пакетов>/<стиль>/<стиль>.glb. Папка или имя без .glb: файл с именем папки", subtype="FILE_PATH", default="")
        ref_floor_h: FloatProperty(name="Высота этажа, ю", description="Высота стеновых блоков эталона. Кратна 0.5 ю; одна на весь стиль", default=3.0, min=1.0, max=6.0, step=50, precision=2)
        ref_wall_t: FloatProperty(name="Толщина стены, ю", description="Толщина блоков между углов у эталона. Кратна 0.5 ю", default=0.5, min=0.5, max=2.0, step=50, precision=2)
        role_preset: EnumProperty(name="Роль", description="Роль, которая запишется выделенным объектам", items=ROLE_PRESETS, default="blk_wall_span_low")
        variant: IntProperty(name="Номер или вариант", description="Блок: 1 без суффикса, 2 и больше дают _v2, _v3. Деталь: номер N в det_<тип>_<N>. Для остальных ролей не используется", default=1, min=1, max=99)
        slot_w: FloatProperty(name="Ширина проёма, ю", description="Custom Property w слота: ширина проёма. Кратна 0.1 ю", default=1.0, min=0.1, max=10.0, step=10, precision=2)
        slot_h: FloatProperty(name="Высота проёма, ю", description="Custom Property h слота: высота проёма. Кратна 0.1 ю", default=1.2, min=0.1, max=10.0, step=10, precision=2)
        wrap: IntProperty(name="Перенос строк", description="Ширина строки отчёта в панели, символов", default=46, min=24, max=200)
        show_info: BoolProperty(name="Показывать INFO", description="Показывать справочные строки (числа, список недостающих блоков); в тексте и буфере они есть всегда", default=False)

    def settings(scene=None):
        return (scene or bpy.context.scene).ec_building

    def _report(op, level, msg):
        op.report({level}, msg)

    class ECB_OT_check_all(bpy.types.Operator):
        bl_idname = "ecbuild.check_all"
        bl_label = "Проверить всё"
        bl_description = "Запускает все семь шагов проверки пакета. Результат по шагам в панели «4. Проверка», полный отчёт в буфере обмена и в тексте EC_building_report"

        def execute(self, context):
            results = run_steps(snapshot(context.scene))
            text = store_results(results, "Проверка пакета")
            copied = copy_to_clipboard(text)
            flat = [it for n in results for it in results[n]]
            e, w, i = summarize(flat)
            _report(self, "WARNING" if e else "INFO", "Проверка: ERROR %d, WARN %d, INFO %d%s" % (e, w, i, ". Отчёт в буфере обмена" if copied else ""))
            return {"FINISHED"}

    class ECB_OT_check_step(bpy.types.Operator):
        bl_idname = "ecbuild.check_step"
        bl_label = "Проверить шаг"
        bl_description = "Запускает только этот шаг проверки. Остальные шаги не трогаются"
        step: IntProperty(name="Шаг", description="Номер шага проверки, 1..7", default=1, min=1, max=7)

        def execute(self, context):
            results = run_steps(snapshot(context.scene), self.step)
            store_results({**{n: [(lv, tx, None) for lv, tx in LAST["steps"].get(n, [])] for n in LAST["steps"] if n != self.step}, **results}, "Проверка пакета")
            e, w, i = summarize(results[self.step])
            _report(self, "WARNING" if e else "INFO", "Шаг %d: ERROR %d, WARN %d, INFO %d" % (self.step, e, w, i))
            return {"FINISHED"}

    class ECB_OT_copy_report(bpy.types.Operator):
        bl_idname = "ecbuild.copy_report"
        bl_label = "Копировать отчёт"
        bl_description = "Копирует последний отчёт в буфер обмена"

        def execute(self, context):
            ok = copy_to_clipboard(LAST["text"]) if LAST["text"] else False
            _report(self, "INFO" if ok else "WARNING", "Отчёт скопирован" if ok else "Нечего копировать или буфер обмена недоступен")
            return {"FINISHED"}

    class ECB_OT_open_report(bpy.types.Operator):
        bl_idname = "ecbuild.open_report"
        bl_label = "Открыть в Text"
        bl_description = "Открывает последний отчёт в новом окне Blender (редактор Text, с переносом строк)"

        def execute(self, context):
            ok = open_text_window(REPORT_TEXT)
            _report(self, "INFO" if ok else "WARNING", "Окно открыто" if ok else "Окно не открылось: откройте текст EC_building_report в редакторе Text")
            return {"FINISHED"}

    class ECB_OT_make_ref(bpy.types.Operator):
        bl_idname = "ecbuild.make_ref"
        bl_label = "Создать эталон"
        bl_description = "Создаёт (или пересоздаёт) коллекцию EC_REF_Building: блоки фундамента, стены и крыши, окно и слот. Эталон проходит все правила, в проверку и экспорт не входит"
        bl_options = {"REGISTER", "UNDO"}

        def execute(self, context):
            s = settings(context.scene)
            make_reference(context.scene, s.ref_floor_h, s.ref_wall_t)
            _report(self, "INFO", "Эталон создан в коллекции %s" % REF_COLLECTION)
            return {"FINISHED"}

    class ECB_OT_make_work(bpy.types.Operator):
        bl_idname = "ecbuild.make_work"
        bl_label = "Создать рабочую коллекцию"
        bl_description = "Создаёт коллекцию EC_Pack с корнем пакета (Empty, role = bld_pack, свойства style и module). Если корень уже есть, обновляет его style"
        bl_options = {"REGISTER", "UNDO"}

        def execute(self, context):
            ensure_work(context.scene, settings(context.scene).style_id)
            _report(self, "INFO", "Рабочая коллекция %s готова" % WORK_COLLECTION)
            return {"FINISHED"}

    class ECB_OT_copy_ref(bpy.types.Operator):
        bl_idname = "ecbuild.copy_ref"
        bl_label = "Копировать в рабочую"
        bl_description = "Копирует выделенные блоки и детали эталона (вместе со слотами) в рабочую коллекцию под корень пакета. Если роль занята, копия получает следующий вариант _v2 или номер. Данные меша копируются: эталон не меняется"
        bl_options = {"REGISTER", "UNDO"}
        all_parts: BoolProperty(name="Весь эталон", description="Копировать все блоки и детали эталона, а не только выделенные", default=False)

        def execute(self, context):
            coll = bpy.data.collections.get(REF_COLLECTION)
            if coll is None:
                _report(self, "WARNING", "Эталона нет: нажмите «Создать эталон»")
                return {"CANCELLED"}
            src = list(coll.objects) if self.all_parts else [o for o in context.selected_objects if o.name in coll.objects]
            if not src:
                _report(self, "WARNING", "Выделите блоки эталона или нажмите «Копировать весь эталон»")
                return {"CANCELLED"}
            root, made = copy_ref_to_work(context.scene, src, settings(context.scene).style_id)
            _report(self, "INFO", "Скопировано частей: %d" % len(made))
            return {"FINISHED"} if made else {"CANCELLED"}

    class ECB_OT_set_role(bpy.types.Operator):
        bl_idname = "ecbuild.set_role"
        bl_label = "Назначить роль выделенным"
        bl_description = "Записывает Custom Property role выделенным объектам (из шаблона и номера). Имя объекта не меняется: кнопка «Имя по роли»"
        bl_options = {"REGISTER", "UNDO"}

        def execute(self, context):
            s = settings(context.scene)
            objs = selected_pack_objects(context)
            if not objs:
                _report(self, "WARNING", "Нет выделенных объектов")
                return {"CANCELLED"}
            role = compose_role(s.role_preset, s.variant)
            for o in objs:
                o["role"] = role
            _report(self, "INFO", "Роль %s записана: %d" % (role, len(objs)))
            return {"FINISHED"}

    class ECB_OT_clear_role(bpy.types.Operator):
        bl_idname = "ecbuild.clear_role"
        bl_label = "Удалить роль"
        bl_description = "Удаляет Custom Property role у выделенных объектов"
        bl_options = {"REGISTER", "UNDO"}

        def execute(self, context):
            n = 0
            for o in selected_pack_objects(context):
                if "role" in o.keys():
                    del o["role"]
                    n += 1
            _report(self, "INFO", "Ролей удалено: %d" % n)
            return {"FINISHED"}

    class ECB_OT_set_slot(bpy.types.Operator):
        bl_idname = "ecbuild.set_slot"
        bl_label = "Записать размер слота"
        bl_description = "Записывает Custom Property w и h (ширина и высота проёма) выделенным слотам"
        bl_options = {"REGISTER", "UNDO"}

        def execute(self, context):
            s = settings(context.scene)
            n = 0
            for o in selected_pack_objects(context):
                p = parse_role(role_of(o))
                if p is not None and p[0] == "slot":
                    o["w"], o["h"] = float(s.slot_w), float(s.slot_h)
                    n += 1
            _report(self, "INFO" if n else "WARNING", "Слотов обновлено: %d" % n if n else "Среди выделенных нет слотов (роль slot_*)")
            return {"FINISHED"} if n else {"CANCELLED"}

    class ECB_OT_rename(bpy.types.Operator):
        bl_idname = "ecbuild.rename"
        bl_label = "Имя по роли"
        bl_description = "Называет выделенные объекты по их роли (имя узла = роль). Если имя занято другим объектом, объект пропускается"
        bl_options = {"REGISTER", "UNDO"}

        def execute(self, context):
            n, skipped = 0, []
            for o in selected_pack_objects(context):
                role = role_of(o)
                if not role or o.name == role:
                    continue
                other = bpy.data.objects.get(role)
                if other is not None and other is not o:
                    skipped.append(o.name)
                    continue
                o.name = role
                n += 1
            msg = "Переименовано: %d" % n + ("; пропущено (имя занято): %s" % ", ".join(skipped) if skipped else "")
            _report(self, "WARNING" if skipped else "INFO", msg)
            return {"FINISHED"}

    class ECB_OT_prepare(bpy.types.Operator):
        bl_idname = "ecbuild.prepare"
        bl_label = "Применить повороты и масштаб"
        bl_description = "Выделенным мешам: Apply Rotation и Scale (расположение не трогается). Слоты-дети остаются на месте. Если ничего не выделено, обрабатываются все меши корня пакета"
        bl_options = {"REGISTER", "UNDO"}

        def execute(self, context):
            objs = [o for o in selected_pack_objects(context) if o.type == "MESH"]
            if not objs:
                root = find_root(context.scene)
                objs = [o for o in root.children_recursive if o.type == "MESH"] if root else []
            problems = prepare_transforms(context.scene, objs)
            _report(self, "WARNING" if problems else "INFO", "; ".join(problems) if problems else "Трансформы применены: %d" % len(objs))
            return {"FINISHED"}

    class ECB_OT_fix_origin(bpy.types.Operator):
        bl_idname = "ecbuild.fix_origin"
        bl_label = "Origin по правилу"
        bl_description = "Блоку: origin в минимальный угол габарита. Детали: origin в центр по X и Z, на заднюю грань (Y = 0). Меш не двигается в мире, слоты остаются на месте. Нужна роль и применённые трансформы"
        bl_options = {"REGISTER", "UNDO"}

        def execute(self, context):
            n, problems = 0, []
            for o in selected_pack_objects(context):
                if o.type != "MESH":
                    continue
                msg = fix_origin(o)
                if msg:
                    problems.append("%s: %s" % (o.name, msg))
                else:
                    n += 1
            _report(self, "WARNING" if problems else "INFO", ("Origin выставлен: %d. " % n) + "; ".join(problems))
            return {"FINISHED"}

    class ECB_OT_export(bpy.types.Operator):
        bl_idname = "ecbuild.export"
        bl_label = "Экспорт .glb"
        bl_description = "Проверка, экспорт корня пакета с потомками (даже если проверка нашла ERROR) и сверка ролей в готовом файле. Отчёт в буфере обмена и в тексте EC_building_report"

        def execute(self, context):
            s = settings(context.scene)
            path = resolve_export_path(bpy.path.abspath(s.export_path) if s.export_path else "", bpy.path.abspath(s.out_dir), s.style_id)
            ok, msg, rep, n_err = do_export(context.scene, path)
            text = msg + "\n\n" + rep
            LAST["title"], LAST["text"] = "Экспорт: " + msg, text
            write_text(REPORT_TEXT, text)
            copied = copy_to_clipboard(text)
            print(msg)
            print(rep)
            level = "ERROR" if not ok else ("WARNING" if n_err else "INFO")
            self.report({level}, msg + (". Отчёт в буфере обмена" if copied else ""))
            return {"FINISHED"} if ok else {"CANCELLED"}

    # ---- панели: главная и сворачиваемые блоки (все закрыты по умолчанию)

    class ECB_PT_main(bpy.types.Panel):
        bl_label = "EC Building: пакет блоков зданий"
        bl_idname = "ECB_PT_main"
        bl_space_type = "VIEW_3D"
        bl_region_type = "UI"
        bl_category = CATEGORY

        def draw(self, context):
            s = settings(context.scene)
            lay = self.layout
            lay.prop(s, "style_id")
            lay.operator("ecbuild.check_all", icon="CHECKMARK")

    class _Sub(bpy.types.Panel):
        """База подпанелей: закрыты по умолчанию"""
        bl_space_type = "VIEW_3D"
        bl_region_type = "UI"
        bl_category = CATEGORY
        bl_parent_id = "ECB_PT_main"
        bl_options = {"DEFAULT_CLOSED"}

    class ECB_PT_ref(_Sub):
        bl_label = "1. Эталон и рабочая коллекция"
        bl_idname = "ECB_PT_ref"

        def draw(self, context):
            s, lay = settings(context.scene), self.layout
            lay.prop(s, "ref_floor_h")
            lay.prop(s, "ref_wall_t")
            lay.operator("ecbuild.make_ref", icon="MESH_CUBE")
            lay.operator("ecbuild.make_work", icon="OUTLINER_OB_GROUP_INSTANCE")
            row = lay.row(align=True)
            op = row.operator("ecbuild.copy_ref", text="Выделенные", icon="DUPLICATE")
            op.all_parts = False
            op = row.operator("ecbuild.copy_ref", text="Весь эталон", icon="DUPLICATE")
            op.all_parts = True

    class ECB_PT_roles(_Sub):
        bl_label = "2. Роли и размеры слота"
        bl_idname = "ECB_PT_roles"

        def draw(self, context):
            s, lay = settings(context.scene), self.layout
            lay.prop(s, "role_preset", text="")
            lay.prop(s, "variant")
            lay.operator("ecbuild.set_role", icon="OBJECT_DATA")
            row = lay.row(align=True)
            row.operator("ecbuild.clear_role", icon="X")
            row.operator("ecbuild.rename", icon="FONT_DATA")
            box = lay.box()
            box.prop(s, "slot_w")
            box.prop(s, "slot_h")
            box.operator("ecbuild.set_slot", icon="EMPTY_AXIS")

    class ECB_PT_prepare(_Sub):
        bl_label = "3. Подготовка блоков"
        bl_idname = "ECB_PT_prepare"

        def draw(self, context):
            lay = self.layout
            lay.operator("ecbuild.prepare", icon="OBJECT_ORIGIN")
            lay.operator("ecbuild.fix_origin", icon="PIVOT_BOUNDBOX")

    class ECB_PT_check(_Sub):
        bl_label = "4. Проверка по шагам"
        bl_idname = "ECB_PT_check"

        def draw(self, context):
            s, lay = settings(context.scene), self.layout
            lay.operator("ecbuild.check_all", text="Проверить все шаги", icon="CHECKMARK")
            row = lay.row(align=True)
            row.operator("ecbuild.copy_report", icon="COPYDOWN")
            row.operator("ecbuild.open_report", icon="WINDOW")
            col = lay.column(align=True)
            col.prop(s, "wrap")
            col.prop(s, "show_info")

    def make_step_panel(n, title, hint):
        class _StepPanel(bpy.types.Panel):
            bl_label = "Шаг %d. %s" % (n, title)
            bl_idname = "ECB_PT_step%d" % n
            bl_space_type = "VIEW_3D"
            bl_region_type = "UI"
            bl_category = CATEGORY
            bl_parent_id = "ECB_PT_check"
            bl_options = {"DEFAULT_CLOSED"}

            def draw_header(self, context):
                c = LAST["counts"].get(n)
                icon = "BLANK1" if c is None else ("ERROR" if c[0] else ("QUESTION" if c[1] else "CHECKMARK"))
                self.layout.label(text="", icon=icon)

            def draw(self, context):
                s, lay = settings(context.scene), self.layout
                draw_wrapped(lay, "INFO", hint, s.wrap)
                op = lay.operator("ecbuild.check_step", text="Проверить шаг %d" % n, icon="CHECKMARK")
                op.step = n
                lines = LAST["steps"].get(n)
                if lines is None:
                    lay.label(text="Ещё не запускался")
                    return
                order = {"ERROR": 0, "WARN": 1, "INFO": 2}
                shown = 0
                for lv, tx in sorted(lines, key=lambda x: order[x[0]]):
                    if lv == "INFO" and not s.show_info:
                        continue
                    draw_wrapped(lay, lv, tx, s.wrap)
                    shown += 1
                if not shown:
                    lay.label(text="Замечаний нет", icon="CHECKMARK")

        _StepPanel.__name__ = "ECB_PT_step%d" % n
        return _StepPanel

    STEP_PANELS = tuple(make_step_panel(n, t, h) for n, t, h in STEPS)

    class ECB_PT_export(_Sub):
        bl_label = "5. Экспорт"
        bl_idname = "ECB_PT_export"

        def draw(self, context):
            s, lay = settings(context.scene), self.layout
            lay.prop(s, "out_dir")
            lay.prop(s, "export_path")
            lay.operator("ecbuild.export", icon="EXPORT")

    CLASSES = (ECBuildSettings, ECB_OT_check_all, ECB_OT_check_step, ECB_OT_copy_report, ECB_OT_open_report, ECB_OT_make_ref, ECB_OT_make_work,
               ECB_OT_copy_ref, ECB_OT_set_role, ECB_OT_clear_role, ECB_OT_set_slot, ECB_OT_rename, ECB_OT_prepare, ECB_OT_fix_origin, ECB_OT_export,
               ECB_PT_main, ECB_PT_ref, ECB_PT_roles, ECB_PT_prepare, ECB_PT_check) + STEP_PANELS + (ECB_PT_export,)

    def register():
        for c in CLASSES:
            bpy.utils.register_class(c)
        bpy.types.Scene.ec_building = PointerProperty(type=ECBuildSettings)

    def unregister():
        del bpy.types.Scene.ec_building
        for c in reversed(CLASSES):
            bpy.utils.unregister_class(c)


# ---------------------------------------------------------------- командная строка

def _cli(argv):
    import argparse
    ap = argparse.ArgumentParser(prog="ec_building_tools")
    ap.add_argument("cmd", choices=["check", "export"])
    ap.add_argument("--style", default="")
    ap.add_argument("--out-dir", default=DEFAULT_OUT_DIR, help="папка пакетов (по умолчанию %s)" % DEFAULT_OUT_DIR)
    ap.add_argument("--out", default="", help="путь .glb (по умолчанию <папка пакетов>/<стиль>/<стиль>.glb)")
    a = ap.parse_args(argv)
    scene = bpy.context.scene
    if a.cmd == "check":
        results = run_steps(snapshot(scene))
        print(format_steps_report(results))
        return 1 if any(lv == "ERROR" for n in results for lv, _, _ in results[n]) else 0
    root = find_root(scene)
    style = a.style or (root.get("style") if root is not None else "") or "pack"
    ok, msg, rep, n_err = do_export(scene, resolve_export_path(a.out, a.out_dir, style))
    print(msg)
    print(rep)
    return 0 if ok else 1


if __name__ == "__main__" and bpy is not None:
    if "--" in sys.argv and bpy.app.background:
        sys.exit(_cli(sys.argv[sys.argv.index("--") + 1:]))
    register()
