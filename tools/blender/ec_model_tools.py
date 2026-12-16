"""ec_model_tools: помощник Blender для экспорта моделей в ec-project (0_ATTN_24, шпаргалка: tools/blender/CHEATSHEET.md).

Как пользоваться
  1. В Blender открыть вкладку Scripting, Open, выбрать этот файл, Run Script. В 3D-окне справа (клавиша N) появится вкладка «EC».
     Постоянно: Edit, Preferences, Add-ons, Install from Disk, выбрать этот файл (Blender 4.2 и новее покажет предупреждение про legacy-аддон: это нормально).
  2. Без интерфейса (проверка перед коммитом):
        blender -b <файл>.blend -P tools/blender/ec_model_tools.py -- check
        blender -b <файл>.blend -P tools/blender/ec_model_tools.py -- export --id <id>
     Код возврата 1, если проверка нашла ошибки.

Что делает
  Проверка: берёт кузов (объект с Custom Property role = body) и всё, что в него вложено, и сверяет с правилами 0_ATTN_24 §24.3, §24.4:
  роли, имена, масштаб и поворот, материалы (paint_*), UV и UV2, треугольники, анимации mech_*, метка Z=0 (ось буферов), стандартная высота буферов.
  Помощники: назначить роль, применить трансформы правильно (кузов целиком, детали только поворот и масштаб), эталон «рельс и колёса»,
  ключи покоя и рабочего положения механизма.
  Эталонные плоскости (блок 2) и масштаб модели по известному размеру (блок «2в»): ATTN_24 §24.17.
  Пантограф (блок «3б»): простой процедурный пантограф по NEM 201/202/301 (H0): детали с ролями и origin в шарнирах, ключи подъёма одним действием (ATTN_24 §24.16).
  Надписи (блок «2б»): «Текст в текстуру» запекает объекты Text в атлас PNG и один меш Inscriptions (ATTN_22 I5, CHEATSHEET шаг 13), с табличкой (цвет фона и рамки) по Custom Properties Text (I8c);
  «Текст в меш» превращает крупные рельефные буквы в один экономный меш Lettering (ATTN_22 I6).
  Экспорт: glb с нужными настройками (свойства оператора подбираются под версию Blender), затем tools/glb_preflight.py по готовому файлу.
Из Blender ничего не пишется в репозиторий, кроме самого .glb и атласа надписей <id>_inscriptions.png рядом с ним.
"""
bl_info = {
    "name": "EC model tools",
    "author": "ec-project",
    "version": (1, 2, 0),
    "blender": (4, 2, 0),
    "location": "3D Viewport > Sidebar (N) > EC",
    "description": "Проверка и экспорт моделей вагонов, локомотивов и зданий для ec-project",
    "category": "Import-Export",
}

import contextlib
import json
import math
import os
import re
import struct
import subprocess
import sys
import tempfile
import zlib
from pathlib import Path

import bpy
from bpy.props import BoolProperty, EnumProperty, FloatProperty, FloatVectorProperty, IntProperty, PointerProperty, StringProperty
from mathutils import Matrix, Vector

# ---- Правила (держать в синхроне с tools/glb_preflight.py и 0_ATTN_24 §24.4) ----
ROLE_RE = re.compile(r"^[a-z][a-z0-9_]*$")
DUP_SUFFIX = re.compile(r"[.]\d{3,}$")
DEFAULT_NAMES = re.compile(r"^(Cube|Plane|Sphere|Cylinder|Cone|Torus|Circle|Empty|Suzanne|Light|Camera|Icosphere|Grid)(\.\d+)?$", re.I)
DEBUG_NAMES = {"sphere", "frontmarker", "ax", "ay", "az", "marker"}
MAT_PREFIXES = ("paint_", "trim_", "glass_", "emit_", "rubber_", "metal_")
TRI_BUDGET = {"trains": 50000, "buildings": 30000}
# NEM 303 «Puffer» (2015), H0: высота середины буфера 12.2 ±0.5 мм МОДЕЛИ (таблица «Maße in mm»). Проверяется только высота оси буфера.
# Единица игры = 1 см модели (UNIT_MM = 10): 12.2 мм = 1.22, ±0.5 мм = ±0.05. Метры прототипа переводить не нужно.
BUFFER_H = 1.22
BUFFER_TOL = 0.05
# ВРЕМЕННО: прежняя высота 1.061 (ошибочный пересчёт 12.2 мм в «метры прототипа»). Нужна только для контрольной плоскости EC_ref_plane_legacy, пока
# модели не переделаны под 1.22; после этого удалить константу, поле «Старая высота» и третью плоскость
LEGACY_BUFFER_H = 1.061
# Рабочие папки автора (меняются в панели): исходники .blend и каталог моделей игры
DEFAULT_ART_DIR = r"E:\GodotCopy\Blender\Art"
DEFAULT_MODELS_DIR = r"D:\Godot\ec-project\data\models"
# Эталон пути: колея между внутренними гранями рельсов 1.65, рельс-бокс 0.1 x 25 x 0.25 (вместе 1.85 по ширине), толщина колеса
GAUGE = 1.65
RAIL_W = 0.1
RAIL_LEN = 25.0
RAIL_H = 0.25
WHEEL_T = 0.12
AXLE_R = 0.07
REF_COLLECTION = "EC_ref"
SRC_COLLECTION = "SRC"   # исходная иерархия чужой модели: не проверяется и не экспортируется
REPORT_TEXT = "EC_report"
UV2_REPORT_TEXT = "EC_UV2_report"
PREFLIGHT_TEXT = "EC_preflight"

ROLE_PRESETS = [
    ("body", "body: кузов (корень)", ""),
    ("door_l", "door_l: дверь левая", ""),
    ("door_r", "door_r: дверь правая", ""),
    ("hatch_1", "hatch_1: люк", ""),
    ("pantograph_1", "pantograph_1: пантограф, основание (неподвижное)", ""),
    ("pantograph_lower_1", "pantograph_lower_1: нижний рычаг", ""),
    ("pantograph_upper_1", "pantograph_upper_1: верхний рычаг", ""),
    ("pantograph_head_1", "pantograph_head_1: полоз (токосъём)", ""),
    ("pantograph_lower_f_1", "pantograph_lower_f_1: нижний рычаг ромба, перед", ""),
    ("pantograph_lower_r_1", "pantograph_lower_r_1: нижний рычаг ромба, зад", ""),
    ("pantograph_upper_f_1", "pantograph_upper_f_1: верхний рычаг ромба, перед", ""),
    ("pantograph_upper_r_1", "pantograph_upper_r_1: верхний рычаг ромба, зад", ""),
    ("fan_1", "fan_1: вентилятор", ""),
    ("buffer_1", "buffer_1: ось буфера (высота)", ""),
    ("coupler_f", "coupler_f: сцепка передняя (пустышка, точка сцепки)", ""),
    ("coupler_r", "coupler_r: сцепка задняя (пустышка, точка сцепки)", ""),
    ("headlight_f", "headlight_f: фара передняя (белая)", ""),
    ("headlight_r", "headlight_r: фара задняя (красная)", ""),
    ("cab_light", "cab_light: свет кабины", ""),
    ("emit_chimney", "emit_chimney: дым трубы (пустышка)", ""),
    ("emit_cyl_l", "emit_cyl_l: пар цилиндра слева (пустышка)", ""),
    ("emit_cyl_r", "emit_cyl_r: пар цилиндра справа (пустышка)", ""),
    ("unit_bogie_1", "unit_bogie_1: узел тележки (группа осей, пустышка)", ""),
    ("wheel_1_1", "wheel_1_1: колёсная пара узла 1", ""),
    ("frame_1", "frame_1: рама узла 1", ""),
]

# Последний отчёт: панель, крупное окно, редактор Text и буфер обмена берут его отсюда
LAST = {"title": "", "text": "", "block": REPORT_TEXT, "lines": []}  # lines: [(ERROR|WARN|INFO|SUMMARY, текст)]


# ---------------------------------------------------------------- общее

def settings(scene=None):
    return (scene or bpy.context.scene).ec_tools


def role_of(obj):
    r = obj.get("role")
    return r if isinstance(r, str) else None


def find_body(scene):
    bodies = [o for o in scene.objects if role_of(o) == "body"]
    return bodies


def excluded_collection_names():
    """Имена коллекций EC_ref* и SRC вместе со всеми вложенными в них: объекты оттуда не проверяются «рядом с кузовом» и не экспортируются"""
    out = set()

    def walk(c):
        if c.name in out:
            return
        out.add(c.name)
        for ch in c.children:
            walk(ch)

    for c in bpy.data.collections:
        n = c.name.lower()
        if n.startswith(REF_COLLECTION.lower()) or n == SRC_COLLECTION.lower():
            walk(c)
    return out


def export_set(body):
    """Кузов и все вложенные объекты, которые участвуют в экспорте"""
    return [body] + list(body.children_recursive)


def depsgraph():
    return bpy.context.evaluated_depsgraph_get()


def world_bbox(obj):
    """(min, max) в мировых осях Blender с учётом модификаторов. Для пустышки точка"""
    if obj.type not in {"MESH", "CURVE", "SURFACE", "META", "FONT"}:
        p = obj.matrix_world.translation.copy()
        return p, p.copy()
    ev = obj.evaluated_get(depsgraph())
    pts = [ev.matrix_world @ Vector(c) for c in ev.bound_box]
    lo = Vector((min(p[i] for p in pts) for i in range(3)))
    hi = Vector((max(p[i] for p in pts) for i in range(3)))
    return lo, hi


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


def fcurve_collections(action):
    """Коллекции fcurves действия. Blender 4.4+ хранит их в канальных мешках полос слоёв: по мешку на слот, поэтому видны кривые
    всех объектов многослотового действия (цикл привода, пантограф). action.fcurves в 4.4-4.5 это урезанная совместимость
    (кривые только одного слота), в 5.0 её нет; до 4.3 это единственный способ"""
    out = []
    for layer in getattr(action, "layers", None) or []:
        for strip in layer.strips:
            for cb in getattr(strip, "channelbags", None) or []:
                out.append(cb.fcurves)
    if not out:
        fc = getattr(action, "fcurves", None)
        if fc is not None:
            out.append(fc)
    return out


def iter_fcurves(action):
    for coll in fcurve_collections(action):
        yield from coll


def object_actions(obj):
    ad = obj.animation_data
    out = []
    if ad:
        if ad.action:
            out.append(ad.action)
        for tr in ad.nla_tracks:
            for st in tr.strips:
                if st.action and st.action not in out:
                    out.append(st.action)
    return out


def is_transparent(mat):
    if mat is None or mat.node_tree is None:
        return False
    for n in mat.node_tree.nodes:
        if n.type == "BSDF_PRINCIPLED":
            a = n.inputs.get("Alpha")
            if a is not None and (a.is_linked or a.default_value < 0.99):
                return True
    return False


def repo_root(start=None):
    """Корень репозитория (папка с project.godot): от start, от «Папки моделей» из панели или от файла .blend"""
    cands = []
    if start:
        cands.append(Path(start))
    try:
        md = bpy.context.scene.ec_tools.models_dir
        if md:
            cands.append(Path(bpy.path.abspath(md)))
    except Exception:
        pass
    if bpy.data.filepath:
        cands.append(Path(bpy.data.filepath))
    for c in cands:
        try:
            c = c.resolve()
        except OSError:
            continue
        for d in [c] + list(c.parents):
            if (d / "project.godot").exists():
                return d
    return None


def rest_frame(scene):
    """Кадр покоя модели: самый ранний первый ключ действий mech_* у кузова и потомков (до него поза держится постоянной).
    None, если анимаций механизмов нет"""
    bodies = find_body(scene)
    if len(bodies) != 1:
        return None
    first = None
    for o in export_set(bodies[0]):
        for act in object_actions(o):
            if act.name.startswith("mech_"):
                f = int(math.floor(act.frame_range[0] + 1e-6))
                first = f if first is None else min(first, f)
    return first


@contextlib.contextmanager
def at_rest_frame(scene):
    """Ставит текущий кадр на кадр покоя (rest_frame) и возвращает прежний. Габарит, высоты и трансформы узлов в проверке и в экспорте
    должны быть в позе покоя: на другом кадре дверь открыта, пантограф поднят, а узлы в .glb получили бы позу этого кадра"""
    f = rest_frame(scene)
    saved = scene.frame_current
    moved = f is not None and f != saved
    if moved:
        try:
            scene.frame_set(f)
        except Exception:
            moved = False
    try:
        yield f
    finally:
        if moved:
            try:
                scene.frame_set(saved)
            except Exception:
                pass


def check_model(scene, buffer_h=BUFFER_H, kind="trains", brush=False):
    """Возвращает список (level, text, object_name|None). level: ERROR, WARN, INFO. Проверка идёт на кадре покоя (at_rest_frame)"""
    with at_rest_frame(scene):
        return _check_model(scene, buffer_h, kind, brush)


def _check_model(scene, buffer_h, kind, brush):
    out = []

    def add(level, text, obj=None):
        out.append((level, text, obj.name if obj else None))

    bodies = find_body(scene)
    if len(bodies) != 1:
        add("ERROR", "Объектов с Custom Property role = body: %d, нужен ровно один (кузов)." % len(bodies))
        return out
    body = bodies[0]
    objs = export_set(body)

    if body.parent is not None:
        add("ERROR", "Кузов (body) не должен иметь родителя: он корень модели.", body)
    if body.type != "MESH":
        add("ERROR", "Кузов (body) должен быть мешем, сейчас %s." % body.type, body)

    # корневые объекты рядом с кузовом (кроме эталонов: коллекция EC_ref* или SRC, в том числе вложенная, или имя EC_ref_*)
    skip_cols = excluded_collection_names()
    for o in scene.objects:
        if o.parent is None and o is not body and o.type in {"MESH", "EMPTY"} and not o.name.lower().startswith(REF_COLLECTION.lower()):
            if any(c.name in skip_cols for c in o.users_collection):
                continue
            add("WARN", "Объект '%s' лежит рядом с кузовом и не войдёт в экспорт. Если он нужен, сделайте его потомком кузова; если это эталон, переместите в коллекцию EC_ref или переименуйте EC_ref_* (блок 2, кнопки «Префикс +/-»)." % o.name, o)

    # ---- роли, имена ----
    roles = {}
    for o in objs:
        r = role_of(o)
        if o.get("role") is not None and r is None:
            add("ERROR", "Объект '%s': role должна быть строкой." % o.name, o)
        if o.type == "MESH" and o.data is not None and o.data.get("role") is not None:
            add("ERROR", "Объект '%s': role стоит на данных меша (Object Data), а нужна на объекте (вкладка Object, Custom Properties): иначе игра роль не увидит." % o.name, o)
        if r:
            if not ROLE_RE.match(r):
                add("ERROR", "Объект '%s': роль '%s': только a-z, 0-9, _, начинается с буквы." % (o.name, r), o)
            roles.setdefault(r, []).append(o)
        nm = o.name
        if DUP_SUFFIX.search(nm):
            add("WARN", "Объект '%s': хвост дубля (.001). Id зоны покраски строится из имени узла; переименуйте." % nm, o)
        if " " in nm:
            add("WARN", "Объект '%s': пробел в имени, используйте _." % nm, o)
        if DEFAULT_NAMES.match(nm):
            add("WARN", "Объект '%s': имя по умолчанию, дайте осмысленное." % nm, o)
        if nm.lower() in DEBUG_NAMES:
            add("WARN", "Объект '%s': отладочный, в рабочую модель не экспортируется." % nm, o)
        if o.type in {"CAMERA", "LIGHT"}:
            add("WARN", "Объект '%s' (%s) внутри модели: камеры и свет не экспортируются, свет задаётся LightConfig в Godot." % (nm, o.type), o)
    for r, lst in roles.items():
        if len(lst) > 1:
            add("WARN", "Роль '%s' у %d объектов (%s): игра возьмёт первый. Для пар _l/_r, _1/_2." % (r, len(lst), ", ".join(o.name for o in lst)))

    # ---- трансформы ----
    for o in objs:
        sc = o.matrix_basis.to_scale()
        if any(abs(c - 1.0) > 1e-4 for c in sc):
            add("ERROR", "Объект '%s': масштаб (%.3f, %.3f, %.3f). Нажмите «Применить трансформы» или Ctrl+A, Scale." % (o.name, *sc), o)
        ang = math.degrees(o.matrix_basis.to_quaternion().angle)
        if ang > 0.01:
            add("ERROR" if o is body else "WARN", "Объект '%s': поворот в покое %.2f°. Для оси механизма и кузова нужен Apply Rotation." % (o.name, ang), o)
    if body.matrix_world.translation.length > 1e-3:
        add("WARN", "Кузов смещён от начала координат мира (%.3f, %.3f, %.3f): нулевая точка модели должна быть в центре кузова на оси буферов." %
            tuple(body.matrix_world.translation), body)

    # ---- габарит и метка Z=0 ----
    lo = Vector((1e9, 1e9, 1e9))
    hi = Vector((-1e9, -1e9, -1e9))
    meshes = [o for o in objs if o.type == "MESH"]
    for o in meshes:
        a, b = world_bbox(o)
        for i in range(3):
            lo[i] = min(lo[i], a[i])
            hi[i] = max(hi[i], b[i])
    if meshes:
        length, width, height = hi[1] - lo[1], hi[0] - lo[0], hi[2] - lo[2]
        cx, cy = (hi[0] + lo[0]) / 2.0, (hi[1] + lo[1]) / 2.0
        add("INFO", "Габарит: длина (Y) %.3f, ширина (X) %.3f, высота (Z) %.3f; Z от %.3f до %.3f. Для паспорта: coupler_offset около %.2f." %
            (length, width, height, lo[2], hi[2], length / 2.0))
        if abs(cx) > 0.05 or abs(cy) > 0.05:
            add("WARN", "Центр габарита смещён от нуля: X %.3f, Y %.3f. Origin кузова должен быть в центре по длине и ширине." % (cx, cy), body)
        if lo[2] < -buffer_h - FLANGE_DEPTH:
            add("WARN", "Низ модели Z=%.3f ниже головки рельса (рельс на Z=%.3f при метке Z=0 на оси буферов; реборды колёс уходят ниже головки до %.2f, это допустимо)." %
                (lo[2], -buffer_h, FLANGE_DEPTH), body)
        if length < 3.0 or length > 40.0:
            add("WARN", "Длина %.2f вне ожидаемых 3..40: проверьте масштаб (Unit Scale 1.0, 1 единица = 1 см модели)." % length, body)
        if kind == "trains" and width > 4.5:
            add("WARN", "Ширина %.2f велика для подвижного состава: проверьте масштаб." % width, body)
        add("INFO", "Метка Z=0 это ось буферов; рельс на Z=%.3f. Нос модели смотрит в +Y. В паспорте offset_mesh_y = %.3f." % (-buffer_h, buffer_h))
        add("INFO", "Коллизия кузова (BoxShape3D): size = (%.3f, %.3f, %.3f), position = (%.3f, %.3f, %.3f) в осях Godot." %
            (width, height, length, cx, (hi[2] + lo[2]) / 2.0, -cy))

    # ---- узлы тележек и колёсные пары: unit_bogie_<n> (пустышка; прежнее unit_<n> тоже принимается) с детьми wheel_<n>_<k> и свойством radius ----
    units = [o for o in objs if UNIT_RE.match(role_of(o) or "")]
    for u in units:
        if UNIT_OLD_RE.match(role_of(u) or ""):
            add("WARN", "Узел '%s': прежнее имя роли '%s'. Теперь узлы тележек называются unit_bogie_<n> (прежнее ещё читается): переименуйте роль." % (u.name, role_of(u)), u)
    wheels = [o for o in objs if WHEEL_ROLE_RE.match(role_of(o) or "")]
    inv_b = body.matrix_world.inverted()
    for w in wheels:
        par = w.parent
        if par is None or not UNIT_RE.match(role_of(par) or ""):
            add("ERROR", "Колёсная пара '%s' (role %s): родителем должен быть узел unit_bogie_<n>." % (w.name, role_of(w)), w)
        rad = w.get("radius")
        if isinstance(rad, bool) or not isinstance(rad, (int, float)) or rad <= 0:
            add("ERROR", "Колёсная пара '%s': нет свойства radius (число больше 0: радиус круга катания). Его ставит кнопка «Узел из выделенных колёс»." % w.name, w)
            continue
        if not 0.2 <= rad <= 1.5:
            add("WARN", "Колёсная пара '%s': radius %.3f вне ожидаемых 0.2..1.5 (диаметр 4..30 мм модели; единицы = см модели)." % (w.name, rad), w)
        pw = (inv_b @ w.matrix_world).translation
        if abs(pw.z - (rad - buffer_h)) > 0.02:
            add("WARN", "Колёсная пара '%s': origin на Z=%.3f, а по радиусу %.3f центр оси должен быть на Z=%.3f (радиус минус высота буферов). Проверьте origin и положение." %
                (w.name, pw.z, rad, rad - buffer_h), w)
        if abs(pw.x) > 0.02:
            add("WARN", "Колёсная пара '%s': origin смещён по X на %.3f, пара должна стоять по центру колеи." % (w.name, pw.x), w)
    for u in units:
        if u.type != "EMPTY":
            add("WARN", "Узел '%s' (role %s) должен быть пустышкой." % (u.name, role_of(u)), u)
        kids = [w for w in wheels if w.parent is u]
        if not kids:
            add("WARN", "Узел '%s' без колёсных пар: детьми нужны объекты с ролью wheel_<n>_<k>." % u.name, u)
            continue
        rs = [w.get("radius") for w in kids if isinstance(w.get("radius"), (int, float)) and not isinstance(w.get("radius"), bool)]
        ys = [(inv_b @ w.matrix_world).translation.y for w in kids]
        up = (inv_b @ u.matrix_world).translation
        c, offs, _ = unit_layout(ys)
        if rs and max(rs) - min(rs) > 0.01 * max(rs):
            add("WARN", "Узел '%s': колёса разного радиуса (%s). Один узел это один радиус: малые и большие колёса разведите по узлам." % (u.name, ", ".join("%.3f" % r for r in rs)), u)
        if abs(up.y - c) > 0.01:
            add("WARN", "Узел '%s': центр на Y=%.3f, а крайние оси посередине на Y=%.3f. Origin узла ставьте между крайними осями." % (u.name, up.y, c), u)
        if abs(up.x) > 0.02:
            add("WARN", "Узел '%s': смещён по X на %.3f, ожидается 0 (по центру колеи)." % (u.name, up.x), u)
        if rs:
            r_mean = sum(rs) / len(rs)
            if abs(up.z - (r_mean - buffer_h)) > 0.02:
                add("WARN", "Узел '%s': Z=%.3f, а по радиусу %.3f ось должна быть на Z=%.3f." % (u.name, up.z, r_mean, r_mean - buffer_h), u)
            add("INFO", unit_draft_text(u.name, unit_draft(c, ys, r_mean)), u)
    if wheels and not units:
        add("WARN", "Есть колёсные пары, но нет узлов unit_bogie_<n>: колёса должны быть детьми узлов.")

    # ---- буфер (NEM 303): проверяется только высота оси ----
    # Ось буфера: у пустышки её положение, у меша центр габарита (origin меша не влияет). Если меш не симметричен
    # (рассекатель снега, подножка), центр габарита не ось буфера: тогда нужна пустышка buffer_1 на оси.
    # Достаточно одного буфера; роли buffer_2... в старых моделях допустимы
    bufs = [o for r, lst in roles.items() if r.startswith("buffer") for o in lst]
    if bufs:
        zs = []
        for o in bufs:
            a_, b_ = world_bbox(o)
            zc = (a_[2] + b_[2]) / 2.0
            zs.append(zc)
            if o.type == "MESH":
                add("INFO", "Буфер '%s' (%s): ось по центру габарита меша, Z=%.3f (origin не учитывается)." % (o.name, role_of(o), zc), o)
                if b_[2] - a_[2] > 0.6:
                    add("WARN", "Буфер '%s': меш высотой %.2f, это не похоже на буфер (рассекатель, подножка?). Ось по центру габарита может не совпасть с осью буфера: "
                                "уберите роль и поставьте пустышку на ось (кнопка «Создать пустышку буфера»)." % (o.name, b_[2] - a_[2]), o)
            else:
                add("INFO", "Буфер '%s' (%s): пустышка, ось в её положении, Z=%.3f." % (o.name, role_of(o), zc), o)
        mean_z = sum(zs) / len(zs)
        add("INFO", "Буферы (%d): ось на Z=%.3f относительно метки (NEM 303: на метке, допуск %.3f)." % (len(bufs), mean_z, BUFFER_TOL))
        if abs(mean_z) > BUFFER_TOL:
            add("ERROR", "Ось буфера на Z=%.3f, а должна быть на метке Z=0 (допуск NEM 303 ±%.3f): иначе вагон встанет буферами на другой высоте." % (mean_z, BUFFER_TOL))
        if max(zs) - min(zs) > BUFFER_TOL:
            add("WARN", "Оси буферов разной высоты (разброс %.3f)." % (max(zs) - min(zs)))
    else:
        add("WARN", "Нет объекта с ролью buffer_1: высоту оси буфера проверить нельзя. Назначьте buffer_1 мешу буфера или поставьте пустышку на ось "
                    "кнопкой «Создать пустышку буфера» (если буферов в модели нет, пустышка на стандартной высоте тоже годится).")

    # ---- меши: материалы, UV, треугольники ----
    tris = 0
    mats = {}
    uv2_missing = 0
    uv2_missing_names = []
    for o in meshes:
        tris += tri_count(o)
        if not o.material_slots:
            add("WARN", "Меш '%s': нет материалов." % o.name, o)
        for sl in o.material_slots:
            if sl.material is None:
                add("WARN", "Меш '%s': пустой слот материала." % o.name, o)
            else:
                mats[sl.material.name] = sl.material
        if o.name in (INS_MESH, LET_MESH):
            continue    # надписи: у квадратов (I5) одна UV-карта на атлас, у объёмных букв (I6) UV нет, UV2 не нужна ни тем, ни другим
        uvs = len(o.data.uv_layers)
        if uvs == 0:
            add("WARN", "Меш '%s': нет UV-карт (кнопка «Создать UV1/UV2»)." % o.name, o)
            uv2_missing_names.append(o.name)
        elif uvs < 2:
            uv2_missing += 1
            uv2_missing_names.append(o.name)
        elif uvs > 2:
            add("WARN", "Меш '%s': UV-карт %d, игра использует две (UV1 для текстур, UV2 для кисти и запекания): лишние уберите (кнопка «Убрать лишние UV»)." % (o.name, uvs), o)
    if tris > TRI_BUDGET.get(kind, 50000):
        add("WARN", "Треугольников %d, бюджет около %d." % (tris, TRI_BUDGET.get(kind, 50000)))
    add("INFO", "Мешей %d, материалов %d, треугольников %d." % (len(meshes), len(mats), tris))
    if uv2_missing_names:
        add("WARN" if brush else "INFO", "Нет второй UV-карты (UV2) у мешей: %s. Она нужна кисти Library (кнопка «Создать UV1/UV2»); без неё работает покраска по зонам." %
            ", ".join(uv2_missing_names[:8]) + (" и ещё %d" % (len(uv2_missing_names) - 8) if len(uv2_missing_names) > 8 else ""))
    paint = [n for n in mats if n.lower().startswith("paint_")]
    for name, mat in mats.items():
        if DUP_SUFFIX.search(name):
            add("WARN", "Материал '%s': хвост дубля (.001), переименуйте или слейте." % name)
        if is_transparent(mat) and not name.lower().startswith(("glass_", "emit_")) and name != INS_MATERIAL:
            add("WARN", "Материал '%s' прозрачный, но имя не glass_*/emit_*." % name)
    if mats and not paint:
        add("WARN", "Нет материалов paint_*: «Весь корпус» зальёт все непрозрачные поверхности. Красимые материалы назовите paint_body, paint_roof и т. д.")
    plain = sorted(n for n in mats if not n.lower().startswith(MAT_PREFIXES))
    if paint and plain:
        add("INFO", "Материалы без префикса (красить не будут): %s." % ", ".join(plain))

    # ---- надписи (I5): Text внутри модели и запечённые квадраты ----
    for o in objs:
        if o.type == "FONT":
            add("WARN", "Объект Text '%s' внутри модели: экспорт превратит его в меш (буквы в треугольниках). Запеките его кнопкой «Текст в текстуру» "
                        "(блок «Надписи») или уберите из потомков кузова." % o.name, o)
    for o in meshes:
        if o.name != INS_MESH:
            continue
        quads = tri_count(o) // 2
        im = None
        for sl in o.material_slots:
            if sl.material is not None and sl.material.name == INS_MATERIAL and sl.material.node_tree is not None:
                im = next((n.image for n in sl.material.node_tree.nodes if n.type == "TEX_IMAGE" and n.image is not None), None)
        if im is None:
            add("WARN", "Меш надписей '%s': нет материала '%s' с атласом (запеките заново кнопкой «Текст в текстуру»)." % (o.name, INS_MATERIAL), o)
        else:
            add("INFO", "Надписи: %d квадратов (%d треугольников), атлас %d x %d px." % (quads, quads * 2, im.size[0], im.size[1]), o)
            if max(im.size[0], im.size[1]) > INS_ATLAS_MAX:
                add("WARN", "Атлас надписей %d x %d больше предела %d: увеличьте «мм на пиксель» и запеките заново." % (im.size[0], im.size[1], INS_ATLAS_MAX), o)

    for o in meshes:
        if o.name != LET_MESH:
            continue
        lt = tri_count(o)
        add("INFO", "Объёмные надписи (меш '%s'): %d треугольников." % (o.name, lt), o)
        if lt > LET_TRI_WARN:
            add("WARN", "Объёмные надписи занимают %d треугольников (порог %d): уменьшите разрешение кривых или переведите мелкие надписи в «Текст в текстуру»." % (lt, LET_TRI_WARN), o)

    # ---- анимации ----
    seen = set()
    for o in objs:
        for act in object_actions(o):
            if act.name in seen:
                continue
            seen.add(act.name)
            if not act.name.startswith("mech_"):
                add("WARN", "Действие '%s' (объект '%s'): имя не mech_<id>. Механизмы называются mech_door_l и т. п." % (act.name, o.name), o)
            if role_of(o) is None:
                add("ERROR", "Действие '%s' двигает '%s' без роли: игра найдёт часть только по роли." % (act.name, o.name), o)
            kinds = set()
            nonlin, open_ch, cyc = 0, 0, bool(o.get("ec_cycle"))
            for fc in iter_fcurves(act):
                path = fc.data_path
                vals = [kp.co[1] for kp in fc.keyframe_points]
                moved = bool(vals) and (max(vals) - min(vals)) > 1e-4  # канал с ключами покоя без изменения не считается движением
                if path == "location" and moved:
                    kinds.add("move")
                elif path.startswith("rotation") and moved:
                    kinds.add("rot")
                elif path == "scale" and moved:
                    add("WARN", "Действие '%s': анимация масштаба не поддерживается." % act.name, o)
                if any(kp.interpolation != "LINEAR" for kp in fc.keyframe_points):
                    nonlin += 1
                if cyc and len(fc.keyframe_points) > 1:
                    v0, v1 = fc.keyframe_points[0].co[1], fc.keyframe_points[-1].co[1]
                    if fc.data_path == "rotation_quaternion":
                        v0, v1 = abs(v0), abs(v1)   # q и -q это один поворот: деталь, делающая полный оборот, замыкается со сменой знака
                    if abs(v0 - v1) > 1e-4:
                        open_ch += 1
            if nonlin:
                add("WARN", "Действие '%s': у %d каналов интерполяция не Linear (плавность даёт игра). Кнопка «Ключи → Linear» в блоке 3." % (act.name, nonlin), o)
            if open_ch:
                add("WARN", "Действие '%s': цикл не замкнут у %d каналов, последний ключ должен равняться первому. Запустите «Нормализовать привод колеса» заново." % (act.name, open_ch), o)
            if cyc:
                fr = act.frame_range
                add("INFO", "Цикл привода '%s': кадры %d..%d, %d кадров на оборот колеса (последний замыкающий)." % (act.name, fr[0], fr[1], int(round(fr[1] - fr[0]))), o)
            if kinds == {"move", "rot"} and not o.get("ec_cycle") and not o.get("ec_compound"):   # цикл привода (ec_cycle) и составной механизм (ec_compound, пантограф) двигают деталь и сдвигом и поворотом по замыслу
                add("WARN", "Действие '%s': и сдвиг, и поворот. Один механизм это одно движение: разделите на две детали." % act.name, o)
            declared = o.get("mech_id")
            if isinstance(declared, str) and declared and act.name != "mech_" + declared:
                add("WARN", "Объект '%s': свойство mech_id = '%s', а действие называется '%s' (ожидается mech_%s)." % (o.name, declared, act.name, declared), o)
            fr = act.frame_range
            add("INFO", "Механизм '%s' (роль %s): %s, кадры %d..%d." % (act.name, role_of(o), "/".join(sorted(kinds)) or "движения между ключами нет", fr[0], fr[1]), o)
    for act in bpy.data.actions:
        if act.name.startswith("mech_") and act.name not in seen:
            add("INFO", "Действие '%s' ни к одному объекту модели не привязано, в экспорт не попадёт." % act.name)
    out.extend(check_pantographs(objs, buffer_h))
    return out


def summarize(items):
    e = sum(1 for lv, _, _ in items if lv == "ERROR")
    w = sum(1 for lv, _, _ in items if lv == "WARN")
    i = sum(1 for lv, _, _ in items if lv == "INFO")
    return e, w, i


def format_report(items):
    order = {"ERROR": 0, "WARN": 1, "INFO": 2}
    lines = ["[%s] %s" % (lv, tx) for lv, tx, _ in sorted(items, key=lambda x: order[x[0]])]
    e, w, i = summarize(items)
    lines.append("")
    lines.append("Итог: ERROR %d, WARN %d, INFO %d" % (e, w, i))
    return "\n".join(lines)


def write_text(name, text):
    t = bpy.data.texts.get(name) or bpy.data.texts.new(name)
    t.clear()
    t.write(text)


def wrap_text(text, width):
    """Перенос строки по ширине в символах (для подписей панели и окна)"""
    import textwrap
    return textwrap.wrap(text, width=max(20, int(width)), break_long_words=True, break_on_hyphens=False) or [""]


def parse_report_lines(text):
    """Строки отчёта: '[ERROR] ...' -> ('ERROR', ...); итоговая строка -> ('SUMMARY', ...)"""
    import re as _re
    out = []
    for ln in text.splitlines():
        m = _re.match(r"^\[(ERROR|WARN|INFO)\]\s*(.*)$", ln)
        if m:
            out.append((m.group(1), m.group(2)))
        elif ln.startswith("Итог"):
            out.append(("SUMMARY", ln))
    return out


def copy_to_clipboard(text):
    """Копирует в буфер обмена. True, если после записи буфер не пуст (без окна, например в blender -b, буфер не работает)"""
    try:
        wm = bpy.context.window_manager
        wm.clipboard = text
        return wm.clipboard != ""
    except Exception:
        return False


def publish_report(title, text, block=REPORT_TEXT):
    """Делает отчёт видимым везде: панель, окно, текстовый блок и буфер обмена. Возвращает True, если скопирован в буфер"""
    LAST["title"] = title
    LAST["text"] = text
    LAST["block"] = block
    LAST["lines"][:] = parse_report_lines(text)
    write_text(block, text)
    return copy_to_clipboard(text)


def open_text_window(block_name):
    """Открывает текстовый блок в новом окне Blender (редактор Text, с переносом строк). True при успехе"""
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
    """Подпись с переносом: первая строка с иконкой уровня, остальные с отступом"""
    icon = {"ERROR": "ERROR", "WARN": "QUESTION", "INFO": "INFO"}.get(level, "NONE")
    col = layout.column(align=True)
    col.scale_y = 0.85
    col.alert = level == "ERROR"
    for k, part in enumerate(wrap_text(text, width)):
        col.label(text=part, icon=icon if k == 0 else "BLANK1")


# ---------------------------------------------------------------- помощники

def is_animated(obj):
    """Есть ключи, NLA или драйверы: применять такому объекту трансформ нельзя (ключи вернут старые значения)"""
    ad = obj.animation_data
    return bool(object_actions(obj)) or bool(ad and ad.drivers)


def needs_apply(obj, loc):
    """Есть ли что применять: поворот, масштаб (и положение, если loc). Нулевой трансформ не трогаем: Apply сделал бы меш уникальным"""
    m = obj.matrix_basis
    if m.to_quaternion().angle > 1e-5:
        return True
    if any(abs(v - 1.0) > 1e-6 for v in m.to_scale()):
        return True
    return bool(loc and m.translation.length > 1e-6)


def prepare_transforms(scene, notes=None):
    """Кузов: Apply All Transforms. Части: только Rotation и Scale (Location не применяем: он сбросил бы origin шарнира).
    Не трогает объекты с нулевым трансформом (общие меши остаются общими) и анимированные (их нормализует «Привод колеса»);
    пропущенные попадают в notes (список строк)"""
    bodies = find_body(scene)
    if len(bodies) != 1:
        return "Нужен ровно один объект с role = body"
    notes = notes if notes is not None else []
    body = bodies[0]
    view = bpy.context.view_layer
    prev_sel = [o for o in scene.objects if o.select_get()]
    prev_act = view.objects.active
    problems = []

    def apply(obj, loc):
        if not needs_apply(obj, loc):
            return
        if is_animated(obj):
            notes.append("%s: анимирован, трансформ не применён (ключи его сбросят); соберите деталь кнопкой «Нормализовать привод колеса»" % obj.name)
            return
        for o in scene.objects:
            o.select_set(False)
        obj.select_set(True)
        view.objects.active = obj
        try:
            if obj.type == "MESH" and obj.data.users > 1:
                bpy.ops.object.make_single_user(object=True, obdata=True)
            bpy.ops.object.transform_apply(location=loc, rotation=True, scale=True)
        except RuntimeError as e:
            problems.append("%s: %s" % (obj.name, e))

    apply(body, True)
    for o in body.children_recursive:
        if o.type in {"MESH", "EMPTY"}:
            apply(o, False)
    for o in scene.objects:
        o.select_set(False)
    for o in prev_sel:
        o.select_set(True)
    view.objects.active = prev_act
    return "; ".join(problems) if problems else None


# >>> drive-cycle-math
# Чистая математика цикла привода (без bpy и mathutils; проверяется tools/test_drive_cycle.py).
# Матрица это список строк 4x4 (m[строка][столбец], перенос в последнем столбце), кватернион (w, x, y, z).

def _qmul(a, b):
    aw, ax, ay, az = a
    bw, bx, by, bz = b
    return (aw * bw - ax * bx - ay * by - az * bz,
            aw * bx + ax * bw + ay * bz - az * by,
            aw * by - ax * bz + ay * bw + az * bx,
            aw * bz + ax * by - ay * bx + az * bw)


def _qconj(q):
    return (q[0], -q[1], -q[2], -q[3])


def _qdot(a, b):
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2] + a[3] * b[3]


def _qnorm(q):
    n = math.sqrt(_qdot(q, q)) or 1.0
    return (q[0] / n, q[1] / n, q[2] / n, q[3] / n)


def _vlen(v):
    return math.sqrt(v[0] * v[0] + v[1] * v[1] + v[2] * v[2])


def rot_scale(m):
    """Верхняя 3x3 матрицы: M = R * diag(s), R вращение. Отражение (det < 0) уходит знаком в s[0].
    Возвращает (R, (sx, sy, sz), перекос осей: наибольший |cos| угла между колонками)"""
    cols = [(m[0][c], m[1][c], m[2][c]) for c in range(3)]
    norms = [_vlen(c) for c in cols]
    if min(norms) < 1e-12:
        raise ValueError("нулевой масштаб")
    det = (cols[0][0] * (cols[1][1] * cols[2][2] - cols[2][1] * cols[1][2])
           - cols[1][0] * (cols[0][1] * cols[2][2] - cols[2][1] * cols[0][2])
           + cols[2][0] * (cols[0][1] * cols[1][2] - cols[1][1] * cols[0][2]))
    sc = [norms[0] * (-1.0 if det < 0 else 1.0), norms[1], norms[2]]
    unit = [tuple(cols[c][r] / sc[c] for r in range(3)) for c in range(3)]
    rot = [[unit[c][r] for c in range(3)] for r in range(3)]
    skew = 0.0
    for a, b in ((0, 1), (0, 2), (1, 2)):
        d = sum(cols[a][k] * cols[b][k] for k in range(3)) / (norms[a] * norms[b])
        skew = max(skew, abs(d))
    return rot, tuple(sc), skew


def quat_from_rot(r):
    """Кватернион по матрице вращения 3x3 (строки)"""
    t = r[0][0] + r[1][1] + r[2][2]
    if t > 0:
        k = math.sqrt(t + 1.0) * 2
        q = (0.25 * k, (r[2][1] - r[1][2]) / k, (r[0][2] - r[2][0]) / k, (r[1][0] - r[0][1]) / k)
    elif r[0][0] > r[1][1] and r[0][0] > r[2][2]:
        k = math.sqrt(1.0 + r[0][0] - r[1][1] - r[2][2]) * 2
        q = ((r[2][1] - r[1][2]) / k, 0.25 * k, (r[0][1] + r[1][0]) / k, (r[0][2] + r[2][0]) / k)
    elif r[1][1] > r[2][2]:
        k = math.sqrt(1.0 + r[1][1] - r[0][0] - r[2][2]) * 2
        q = ((r[0][2] - r[2][0]) / k, (r[0][1] + r[1][0]) / k, 0.25 * k, (r[1][2] + r[2][1]) / k)
    else:
        k = math.sqrt(1.0 + r[2][2] - r[0][0] - r[1][1]) * 2
        q = ((r[1][0] - r[0][1]) / k, (r[0][2] + r[2][0]) / k, (r[1][2] + r[2][1]) / k, 0.25 * k)
    return _qnorm(q)


def track_from_worlds(worlds):
    """worlds: матрицы 4x4 детали (относительно кузова) по кадрам цикла, кадр 0 это покой.
    Возвращает словарь: u (3x3 R0*S0: в неё переводятся вершины меша, тогда узел стоит без поворота и масштаба),
    loc (положение узла по кадрам), quat (поворот относительно покоя по кадрам, знак непрерывный),
    scale_dev (на сколько менялся масштаб по осям), skew (наибольший перекос осей)"""
    rot0, s0, skew = rot_scale(worlds[0])
    q0c = _qconj(quat_from_rot(rot0))
    u = [[worlds[0][r][c] for c in range(3)] for r in range(3)]
    loc, quat = [], []
    prev = (1.0, 0.0, 0.0, 0.0)
    sdev = 0.0
    for w in worlds:
        rot, sc, sk = rot_scale(w)
        q = _qnorm(_qmul(quat_from_rot(rot), q0c))
        if _qdot(q, prev) < 0:
            q = (-q[0], -q[1], -q[2], -q[3])
        prev = q
        quat.append(q)
        loc.append((w[0][3], w[1][3], w[2][3]))
        sdev = max(sdev, abs(sc[0] - s0[0]), abs(sc[1] - s0[1]), abs(sc[2] - s0[2]))
        skew = max(skew, sk)
    return {"u": u, "loc": loc, "quat": quat, "scale_dev": sdev, "skew": skew}


def wheel_step(w0, w1):
    """Поворот колеса между двумя соседними кадрами в мировых осях: (градусы вокруг +X со знаком, |ось X|).
    Нос модели +Y: качение вперёд это отрицательный поворот вокруг +X"""
    d = _qmul(quat_from_rot(rot_scale(w1)[0]), _qconj(quat_from_rot(rot_scale(w0)[0])))
    if d[0] < 0:
        d = (-d[0], -d[1], -d[2], -d[3])
    vl = _vlen(d[1:])
    if vl < 1e-12:
        return 0.0, 0.0
    ax = d[1] / vl
    return math.degrees(2 * math.atan2(vl, d[0])) * ax, abs(ax)


def cycle_period(step_deg, tol=0.05):
    """Кадров на оборот по шагу колеса (градусы за кадр); None, если оборот не укладывается в целое число кадров"""
    if abs(step_deg) < 1e-6:
        return None
    n = 360.0 / abs(step_deg)
    p = int(round(n))
    return p if p >= 2 and abs(n - p) <= tol else None


def cycle_order(n_src, period, reverse):
    """Номера исходных кадров для кадров цикла 0..period (последний замыкающий, равен нулевому).
    reverse: исходная анимация крутит колесо назад, порядок разворачивается, чтобы рост кадра шёл вперёд по ходу.
    None, если исходных кадров меньше оборота"""
    if period < 2 or n_src < period:
        return None
    return [((-k) % period) if reverse else (k % period) for k in range(period + 1)]


def drive_role(name, prefix="drv_"):
    """Роль детали привода из имени объекта: drv_<имя>, без хвоста дубля и лишних знаков"""
    base = re.sub(r"[.]\d{3,}$", "", name).lower()
    base = re.sub(r"[^a-z0-9_]+", "_", base).strip("_")
    return prefix + (base or "part")
# <<< drive-cycle-math

# >>> unit-math
# Узлы тележек (чистая математика, без bpy; проверяется tools/test_drive_cycle.py).
UNIT_RE = re.compile(r"^unit_(?:bogie_)?(\d+)$")      # unit_bogie_<n>; прежнее unit_<n> принимается (старые модели)
UNIT_OLD_RE = re.compile(r"^unit_\d+$")
WHEEL_ROLE_RE = re.compile(r"^wheel_(\d+)_(\d+)$")
FLANGE_DEPTH = 0.12   # гребень колеса уходит ниже головки рельса: NEM 310, H0, высота гребня D до 1.2 мм (единицы = см модели)


def next_unit_number(roles):
    used = [int(m.group(1)) for m in (UNIT_RE.match(r) for r in roles) if m]
    return max(used) + 1 if used else 1


def unit_layout(ys):
    """ys: положения осей вдоль Y (нос +Y). Возвращает (центр между крайними осями, смещения осей от центра по возрастанию Y, перекос)"""
    v = sorted(ys)
    c = (v[0] + v[-1]) / 2.0
    offs = [y - c for y in v]
    return c, offs, abs(offs[0] + offs[-1])


def axle_radius(axle_z, buffer_h):
    """Радиус круга катания: ось над головкой рельса (рельс на Z = -buffer_h при метке Z=0 на оси буферов)"""
    return axle_z + buffer_h


def unit_draft(center_y, wheel_ys, radius):
    """Числа для BogieConfig в осях Godot (Z Godot = -Y Blender): b_offset_z, радиус, оси по Z относительно узла по возрастанию"""
    return {"b_offset_z": -center_y, "radius": radius, "axles": sorted(-(y - center_y) for y in wheel_ys)}


def unit_draft_text(name, d):
    ax = ", ".join("%.3f" % z for z in d["axles"])
    txt = "Заготовка BogieConfig из узла '%s': b_offset_z = %.3f, радиус колеса = %.3f, оси по Z относительно узла (Godot) = [%s]." % (name, d["b_offset_z"], d["radius"], ax)
    if len(d["axles"]) <= 2 and abs(d["axles"][0] + d["axles"][-1]) < 0.01:
        txt += " Для 1 или 2 симметричных осей: wheel_pair_position = Vector3(0, %.3f, %.3f)." % (d["radius"], abs(d["axles"][-1]))
    else:
        txt += " Больше двух осей: axle_offsets = [%s]. В игре BogieConfig строится из модели сам (ModelRig), паспорт тележек не нужен." % ax
    return txt
# <<< unit-math

# >>> pantograph-math
# Процедурный пантограф: чистая математика и геометрия без bpy (проверяется tools/test_pantograph.py; ATTN_24 §24.16).
# Оси модели: X поперёк, Y вдоль (нос +Y), Z вверх. Рычаги качаются в плоскости YZ вокруг оси X.
# Угол направления phi отсчитывается от +Y к +Z (поворот вокруг +X на +phi).
# Единицы: 1 единица игры = UNIT_MM мм модели H0 (1 единица = 1 см модели: колея 16.5 мм = 1.65, ATTN_25 и ATTN_28). Размеры «как у прототипа» заданы в метрах
# прототипа и переводятся в единицы множителем PK. Нормы MOROP, H0 (мм модели): NEM 201 (положение провода), NEM 202 (рабочая зона и ширина
# токосъёма), NEM 301 (габарит). Менять масштаб проекта: UNIT_MM здесь и в tools/glb_preflight.py (11.494 даёт 1 единицу = 1 м прототипа).
UNIT_MM = 10.0                                     # мм модели H0 в одной единице игры
PROTO_M_PER_UNIT = UNIT_MM * 87.0 / 1000.0         # метров прототипа в одной единице (1:87)
PK = 1.0 / PROTO_M_PER_UNIT                        # единиц игры на метр прототипа
NEM_MM = 1.0 / UNIT_MM                             # единиц игры на 1 мм модели


def nem_mm(mm):
    return mm * NEM_MM


def _m(meters):
    """Метры прототипа в единицы игры"""
    return meters * PK


NEM_WIRE = (nem_mm(60), nem_mm(69), nem_mm(73))    # NEM 201, H0, нормальная колея: HF1 (низшая), HF2 (нормальная), HF3 (высшая), над головкой рельса
NEM_WORK = (nem_mm(60), nem_mm(75))                # NEM 202, H0, нормальная колея: HS1 (низшая рабочая), HS2 (высшая рабочая) положение токосъёма
NEM_USABLE = {"WIDE": nem_mm(18), "NARROW": nem_mm(10)}   # NEM 202 BS1: нужная ширина полоза (система «Breit» DB, ÖBB; «Schmal» SBB, FS, SNCF), допуск +2 мм
NEM_ENV_W = nem_mm(27)                             # NEM 301 B2: ширина габарита вверху (сложенный пантограф не шире)
NEM_ENV_H = nem_mm(55)                             # NEM 301 H4: высота габарита над головкой рельса (сложенный пантограф не выше)
PAN_BOW_W = {"WIDE": _m(1.95), "NARROW": _m(1.45)}  # полная ширина полоза с рогами (типично DB 1950 мм, SBB 1450 мм)
PAN_HC = _m(0.22)                                  # верх контактной вставки над осью шарнира полоза
PAN_BASE_MIN = _m(0.32)                            # ось шарниров над крышей не ниже (изоляторам нужно место)


def pan_params(kind="SINGLE", system="WIDE", n=1, y0=0.0, roof_z=3.0, base_h=None, work_rail=None, buffer_h=1.22,
               knee=-1, a_rest_deg=4.0, a_work_deg=30.0, arm_len=0.0, db=None):
    """Проверяет и дополняет параметры (всё в единицах игры). kind: SINGLE (одноплечевой, колено в сторону knee: +1 нос, -1 хвост) или DIAMOND
    (ромб, две пары рычагов). roof_z: верх крыши по Z модели; base_h: ось шарниров над крышей (по умолчанию 0.4 м прототипа);
    work_rail: высота контакта над рельсом в рабочем положении (по умолчанию NEM 201 HF2); arm_len: длина рычага (0: по углу a_work_deg,
    не короче 0.8 и не длиннее 2.4 м прототипа); db: половина расстояния между нижними шарнирами ромба.
    Возвращает словарь параметров; ValueError, если пантограф так не построить"""
    if kind not in ("SINGLE", "DIAMOND"):
        raise ValueError("тип: SINGLE или DIAMOND")
    if system not in NEM_USABLE:
        raise ValueError("система: WIDE или NARROW")
    base_h = _m(0.4) if base_h is None else base_h
    db = _m(0.3) if db is None else db
    if base_h < PAN_BASE_MIN - 1e-9:
        raise ValueError("высота основания %.2f меньше %.2f: изоляторам нет места" % (base_h, PAN_BASE_MIN))
    work_rail = NEM_WIRE[1] if work_rail is None else work_rail
    z0 = roof_z + base_h
    work_z = work_rail - buffer_h
    h_work = work_z - z0 - PAN_HC
    if h_work < _m(0.3):
        raise ValueError("рабочая высота контакта %.2f над рельсом слишком низка для крыши на Z=%.2f (ось шарниров на Z=%.2f): подъём %.2f меньше %.2f" %
                         (work_rail, roof_z, z0, h_work, _m(0.3)))
    a_rest = math.radians(a_rest_deg)
    if arm_len > 0:
        L = arm_len
    else:
        L = h_work / (2.0 * math.sin(math.radians(a_work_deg)))
        L = max(_m(0.8), min(_m(2.4), L))
    s = h_work / (2.0 * L)
    if s > 0.97:
        raise ValueError("рычаги %.2f не достают до высоты %.2f над рельсом: удлините рычаг (длина не больше %.2f)" % (L, work_rail, _m(2.4)))
    a_work = math.asin(s)
    if a_work <= a_rest + math.radians(3.0):
        raise ValueError("рабочий угол %.1f° не больше угла покоя %.1f°: подъёма нет (короче рычаг или выше контакт)" % (math.degrees(a_work), a_rest_deg))
    return {"kind": kind, "system": system, "n": int(n), "y0": y0, "roof_z": roof_z, "base_h": base_h, "z0": z0, "buffer_h": buffer_h,
            "knee": 1 if knee > 0 else -1, "L": L, "a_rest": a_rest, "a_work": a_work, "db": db if kind == "DIAMOND" else 0.0,
            "work_rail": work_rail, "hc": PAN_HC}


def pan_part_keys(p):
    """Ключи деталей пантографа: base, lower, upper, head (одноплечевой); у ромба lower_f, lower_r, upper_f, upper_r вместо lower и upper"""
    if p["kind"] == "DIAMOND":
        return ["base", "lower_f", "lower_r", "upper_f", "upper_r", "head"]
    return ["base", "lower", "upper", "head"]


def pan_parents(p):
    """Родитель каждой детали (None: кузов). Ребёнок тот, чьё положение меняется при подъёме: верхний рычаг едет с концом нижнего,
    полоз с концом верхнего. У ромба полоз ребёнок переднего верхнего рычага (задний сходится с ним по симметрии)"""
    if p["kind"] == "DIAMOND":
        return {"base": None, "lower_f": "base", "lower_r": "base", "upper_f": "lower_f", "upper_r": "lower_r", "head": "upper_f"}
    return {"base": None, "lower": "base", "upper": "lower", "head": "upper"}


def pan_role(key, n):
    """Роль детали: pantograph_<n> (основание), pantograph_lower_<n>, pantograph_upper_<n>, pantograph_head_<n>; у ромба стороны f и r (вдоль вагона)"""
    if key == "base":
        return "pantograph_%d" % n
    return "pantograph_%s_%d" % (key, n)


def _phi_lower(a, s):
    return a if s > 0 else math.pi - a


def _phi_upper(a, s):
    return math.pi - a if s > 0 else a


def pan_pose(p, u):
    """Мировая поза при подъёме u (0 покой, 1 рабочее): {ключ: ((x, y, z) положение origin в осях кузова, поворот вокруг X в радианах относительно покоя)}.
    Угол нижнего рычага меняется линейно по u; верхний рычаг симметричен нижнему, поэтому полоз остаётся горизонтальным и над основанием,
    а рычаги в шарнире не расходятся"""
    a0, a1 = p["a_rest"], p["a_rest"] + (p["a_work"] - p["a_rest"]) * u
    L, y0, z0, db = p["L"], p["y0"], p["z0"], p["db"]
    hy = y0 + (db if p["kind"] == "DIAMOND" else 0.0)   # origin полоза в его шарнире (у ромба в переднем: полоз ребёнок переднего верхнего рычага)
    out = {"base": ((0.0, y0, z0), 0.0), "head": ((0.0, hy, z0 + 2.0 * L * math.sin(a1)), 0.0)}
    sides = [("", p["knee"])] if p["kind"] == "SINGLE" else [("_f", 1), ("_r", -1)]
    for suf, s in sides:
        yb = y0 + (s * db if p["kind"] == "DIAMOND" else 0.0)
        out["lower" + suf] = ((0.0, yb, z0), _phi_lower(a1, s) - _phi_lower(a0, s))
        out["upper" + suf] = ((0.0, yb + s * L * math.cos(a1), z0 + L * math.sin(a1)), _phi_upper(a1, s) - _phi_upper(a0, s))
    return out


def pan_rest_locals(p):
    """Положение origin каждой детали в осях её родителя в покое (у родителей поворот покоя нулевой): {ключ: (x, y, z)}. Постоянно на всём ходе"""
    rest = pan_pose(p, 0.0)
    par = pan_parents(p)
    out = {}
    for key in pan_part_keys(p):
        o = rest[key][0]
        q = rest[par[key]][0] if par[key] else (0.0, 0.0, 0.0)
        out[key] = (o[0] - q[0], o[1] - q[1], o[2] - q[2])
    return out


def pan_local_rots(p, u):
    """Поворот каждой детали вокруг X относительно родителя при подъёме u: {ключ: радианы}. Нижний рычаг качается, верхний доворачивается, полоз
    компенсирует повороты родителей и остаётся горизонтальным"""
    pose = pan_pose(p, u)
    par = pan_parents(p)
    return {key: pose[key][1] - (pose[par[key]][1] if par[key] else 0.0) for key in pan_part_keys(p)}


def pan_contact_z(p, u):
    """Z верха контактной вставки при подъёме u (метка модели Z=0); высота над рельсом это это значение плюс buffer_h"""
    a1 = p["a_rest"] + (p["a_work"] - p["a_rest"]) * u
    return p["z0"] + 2.0 * p["L"] * math.sin(a1) + p["hc"]


def pan_contact_z_from_lower(p, dphi, side=None):
    """Z верха контактной вставки по повороту нижнего рычага dphi (вокруг X, от покоя): по этому ключу проверка узнаёт рабочую высоту из готового
    .glb. side: сторона колена нижнего рычага (+1 нос, -1 хвост), по умолчанию knee"""
    s = p["knee"] if side is None else side
    return p["z0"] + 2.0 * p["L"] * math.sin(p["a_rest"] + s * dphi) + p["hc"]


def pan_reach(p, a_max_deg=60.0):
    """Высота контакта над рельсом при предельном угле нижнего рычага (запас хода выше рабочего положения)"""
    return p["z0"] + 2.0 * p["L"] * math.sin(math.radians(a_max_deg)) + p["hc"] + p["buffer_h"]


def pan_keyframes(p, frames, segments):
    """Ключи: [(кадр, {ключ: поворот относительно родителя})] по segments+1 отсчётам от покоя до рабочего. Рычаги качаются вокруг одной оси,
    поэтому поворот линеен по u и хватает двух ключей; промежуточные нужны, чтобы Blender (покомпонентная интерполяция кватерниона) не уводил
    угол от линейного"""
    segments = max(1, int(segments))
    return [(round(frames * i / float(segments), 3), pan_local_rots(p, i / float(segments))) for i in range(segments + 1)]


def pan_quat_x(theta):
    return (math.cos(theta / 2.0), math.sin(theta / 2.0), 0.0, 0.0)


def _vsub(a, b):
    return (a[0] - b[0], a[1] - b[1], a[2] - b[2])


def _vcross(a, b):
    return (a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0])


def _vnorm(a):
    ln = math.sqrt(a[0] * a[0] + a[1] * a[1] + a[2] * a[2]) or 1.0
    return (a[0] / ln, a[1] / ln, a[2] / ln)


class PanMesh:
    """Набор коробок и цилиндров с материалами. Грани обходятся против часовой стрелки снаружи (нормали наружу)"""

    def __init__(self, mats):
        self.verts, self.faces, self.fmat, self.mats = [], [], [], list(mats)

    def box(self, mat, c, ex, ey, ez, sx, sy, sz):
        """Коробка с центром c, осями ex, ey, ez (правая тройка единичных векторов), полными размерами sx, sy, sz"""
        k, m = len(self.verts), self.mats.index(mat)
        for dx in (-0.5, 0.5):
            for dy in (-0.5, 0.5):
                for dz in (-0.5, 0.5):
                    self.verts.append(tuple(c[i] + dx * sx * ex[i] + dy * sy * ey[i] + dz * sz * ez[i] for i in range(3)))
        for f in ((0, 1, 3, 2), (4, 6, 7, 5), (0, 4, 5, 1), (2, 3, 7, 6), (0, 2, 6, 4), (1, 5, 7, 3)):
            self.faces.append(tuple(k + i for i in f))
            self.fmat.append(m)

    def cyl(self, mat, p0, p1, r, n=12):
        """Цилиндр от p0 до p1 радиуса r, n граней, с крышками"""
        k, m = len(self.verts), self.mats.index(mat)
        ah = _vnorm(_vsub(p1, p0))
        ref = (1.0, 0.0, 0.0) if abs(ah[0]) < 0.9 else (0.0, 1.0, 0.0)
        u = _vnorm(_vcross(ah, ref))
        v = _vcross(ah, u)
        for q in (p0, p1):
            for i in range(n):
                a = 2.0 * math.pi * i / n
                self.verts.append(tuple(q[j] + r * (math.cos(a) * u[j] + math.sin(a) * v[j]) for j in range(3)))
        for i in range(n):
            j = (i + 1) % n
            self.faces.append((k + i, k + j, k + n + j, k + n + i))
            self.fmat.append(m)
        self.faces.append(tuple(k + i for i in range(n - 1, -1, -1)))
        self.fmat.append(m)
        self.faces.append(tuple(k + n + i for i in range(n)))
        self.fmat.append(m)


PAN_MATS = ("metal_pantograph", "trim_pantograph_insulator", "trim_pantograph_strip")
PAN_COLORS = {"metal_pantograph": (0.50, 0.52, 0.55, 1.0), "trim_pantograph_insulator": (0.62, 0.50, 0.38, 1.0), "trim_pantograph_strip": (0.04, 0.04, 0.04, 1.0)}
_PX = (1.0, 0.0, 0.0)
_PY = (0.0, 1.0, 0.0)
_PZ = (0.0, 0.0, 1.0)


def _arm_mesh(L, phi, xb, xt):
    """Рычаг: два бруса по бокам (x = ±xb) и трубы шарниров на концах (длина ±xt). Origin в нижнем шарнире, форма в позе покоя (направление phi)"""
    me = PanMesh(PAN_MATS)
    ey = (0.0, math.cos(phi), math.sin(phi))
    ez = (0.0, -math.sin(phi), math.cos(phi))
    for sx in (-1.0, 1.0):
        me.box("metal_pantograph", (sx * xb, ey[1] * L / 2.0, ey[2] * L / 2.0), _PX, ey, ez, _m(0.07), L + _m(0.12), _m(0.09))
    for d in (0.0, L):
        c = (0.0, ey[1] * d, ey[2] * d)
        me.cyl("metal_pantograph", (-xt, c[1], c[2]), (xt, c[1], c[2]), _m(0.05))
    return me


def _head_mesh(system, hinges=(0.0,)):
    """Полоз: оси шарниров (по Y от центра полоза: у одноплечевого одна в центре, у ромба две), кронштейн, поперечина, контактная вставка
    (верх на PAN_HC) и два рога (выше вставки)"""
    me = PanMesh(PAN_MATS)
    strip = NEM_USABLE[system] + nem_mm(1.0)
    bow = PAN_BOW_W[system]
    for hy in hinges:
        me.cyl("metal_pantograph", (-_m(0.30), hy, 0.0), (_m(0.30), hy, 0.0), _m(0.05))
    me.box("metal_pantograph", (0.0, 0.0, _m(0.04)), _PX, _PY, _PZ, _m(0.5), _m(0.10), _m(0.08))
    me.box("metal_pantograph", (0.0, 0.0, _m(0.12)), _PX, _PY, _PZ, strip + _m(0.10), _m(0.07), _m(0.08))
    me.box("trim_pantograph_strip", (0.0, 0.0, PAN_HC - _m(0.03)), _PX, _PY, _PZ, strip, _m(0.12), _m(0.06))
    for s in (-1.0, 1.0):
        a = (s * strip / 2.0, 0.0, _m(0.16))
        b = (s * bow / 2.0, 0.0, _m(0.34))
        ex = _vnorm(_vsub(b, a))
        ez = _vcross(ex, _PY)
        ln = math.sqrt(sum((b[i] - a[i]) ** 2 for i in range(3)))
        me.box("metal_pantograph", tuple((a[i] + b[i]) / 2.0 for i in range(3)), ex, _PY, ez, ln + _m(0.02), _m(0.07), _m(0.05))
    return me


def _base_mesh(p):
    """Основание: рама на четырёх изоляторах, подшипники шарниров. Origin в оси нижнего шарнира (на крыше стоят изоляторы)"""
    me = PanMesh(PAN_MATS)
    fy = max(_m(0.8), p["db"] + _m(0.5))
    me.box("metal_pantograph", (0.0, 0.0, -_m(0.16)), _PX, _PY, _PZ, _m(1.5), 2.0 * fy, _m(0.12))
    ys = [0.0] if p["kind"] == "SINGLE" else [-p["db"], p["db"]]
    for y in ys:
        for sx in (-_m(0.45), _m(0.45)):
            me.box("metal_pantograph", (sx, y, -_m(0.10)), _PX, _PY, _PZ, _m(0.12), _m(0.30), _m(0.20))
    for sx in (-_m(0.6), _m(0.6)):
        for sy in (-(fy - _m(0.2)), fy - _m(0.2)):
            me.cyl("trim_pantograph_insulator", (sx, sy, -p["base_h"]), (sx, sy, -_m(0.22)), _m(0.10))
    return me


def pan_build(p):
    """Детали пантографа в покое: {ключ: {"role", "origin" (в осях кузова), "local" (в осях родителя), "parent" (ключ или None), "moving", "mesh"}};
    вершины в осях детали (origin вычтен), поворот покоя вшит в меш, поэтому у объекта в покое поворот нулевой"""
    out = {}
    pose = pan_pose(p, 0.0)
    loc = pan_rest_locals(p)
    par = pan_parents(p)
    L = p["L"]
    for key in pan_part_keys(p):
        side = 1 if key.endswith("_f") else (-1 if key.endswith("_r") else p["knee"])
        if key == "base":
            me = _base_mesh(p)
        elif key == "head":
            if p["kind"] == "DIAMOND":   # шарниры в ±db от центра, origin в переднем
                me = _head_mesh(p["system"], (-p["db"], p["db"]))
                me.verts = [(v[0], v[1] - p["db"], v[2]) for v in me.verts]
            else:
                me = _head_mesh(p["system"])
        elif key.startswith("lower"):
            me = _arm_mesh(L, _phi_lower(p["a_rest"], side), _m(0.42), _m(0.455))
        else:
            me = _arm_mesh(L, _phi_upper(p["a_rest"], side), _m(0.26), _m(0.30))
        out[key] = {"role": pan_role(key, p["n"]), "origin": pose[key][0], "local": loc[key], "parent": par[key], "moving": key != "base", "mesh": me}
    return out


def pan_world_verts(part, loc, dtheta):
    """Вершины детали в оси модели при положении loc и повороте dtheta вокруг X (для проверки)"""
    c, s = math.cos(dtheta), math.sin(dtheta)
    return [(v[0] + loc[0], v[1] * c - v[2] * s + loc[1], v[1] * s + v[2] * c + loc[2]) for v in part["mesh"].verts]


def pan_rest_envelope(parts):
    """(верх по Z, полная ширина по X) сложенного пантографа в оси модели; вершины в осях деталей плюс origin"""
    zs, xs = [], []
    for pt in parts.values():
        for v in pt["mesh"].verts:
            zs.append(v[2] + pt["origin"][2])
            xs.append(v[0] + pt["origin"][0])
    return max(zs), max(xs) - min(xs)


def pan_report(p, parts):
    """Строки отчёта [(уровень, текст)] о построенном пантографе: размеры, нормы NEM, запас хода"""
    out = []
    bh = p["buffer_h"]
    top, width = pan_rest_envelope(parts)
    rail_top = top + bh
    rest_c = pan_contact_z(p, 0.0) + bh
    work_c = pan_contact_z(p, 1.0) + bh
    out.append(("INFO", "Пантограф %d (%s, %s): рычаг %.2f ед. (%.2f м прототипа), угол нижнего рычага покой %.1f° и рабочий %.1f°; ось шарниров на Z=%.3f (крыша Z=%.3f, основание %.2f)." %
                (p["n"], "одноплечевой" if p["kind"] == "SINGLE" else "ромб", "Breit" if p["system"] == "WIDE" else "Schmal", p["L"], p["L"] * PROTO_M_PER_UNIT,
                 math.degrees(p["a_rest"]), math.degrees(p["a_work"]), p["z0"], p["roof_z"], p["base_h"])))
    out.append(("INFO", "Контакт над рельсом: покой %.1f мм модели, рабочее %.1f мм (%.3f и %.3f ед.). NEM 201: провод %.0f..%.0f мм (HF1..HF3), NEM 202: рабочая зона %.0f..%.0f мм (HS1..HS2)." %
                (rest_c / NEM_MM, work_c / NEM_MM, rest_c, work_c, NEM_WIRE[0] / NEM_MM, NEM_WIRE[2] / NEM_MM, NEM_WORK[0] / NEM_MM, NEM_WORK[1] / NEM_MM)))
    reach = pan_reach(p)
    out.append(("INFO", "Запас хода: при угле нижнего рычага 60° контакт на %.1f мм над рельсом (до HS2 нужно %.0f)." % (reach / NEM_MM, NEM_WORK[1] / NEM_MM)))
    if reach < NEM_WORK[1]:
        out.append(("WARN", "Рычаги не достают до верхней рабочей границы NEM 202 (HS2 %.0f мм): запас хода %.1f мм. Удлините рычаг." % (NEM_WORK[1] / NEM_MM, reach / NEM_MM)))
    if not NEM_WORK[0] - 1e-6 <= work_c <= NEM_WORK[1] + 1e-6:
        out.append(("WARN", "Рабочая высота контакта %.1f мм вне рабочей зоны NEM 202 (%.0f..%.0f мм)." % (work_c / NEM_MM, NEM_WORK[0] / NEM_MM, NEM_WORK[1] / NEM_MM)))
    if rail_top > NEM_ENV_H + 1e-6:
        out.append(("WARN", "Сложенный пантограф выше габарита NEM 301 (H4 %.0f мм над рельсом): верх %.1f мм. Опустите крышу или основание (высота основания не меньше %.2f)." %
                    (NEM_ENV_H / NEM_MM, rail_top / NEM_MM, PAN_BASE_MIN)))
    if width > NEM_ENV_W + 1e-6:
        out.append(("WARN", "Сложенный пантограф шире габарита NEM 301 (B2 %.0f мм): ширина %.1f мм." % (NEM_ENV_W / NEM_MM, width / NEM_MM)))
    return out


def pan_uv1(verts, faces):
    """UV1: плоская проекция каждой грани по преобладающей оси нормали, 1 единица UV на 4 единицы игры. Список (u, v) по углам граней в порядке faces"""
    out = []
    for f in faces:
        n = [0.0, 0.0, 0.0]
        for i in range(len(f)):   # нормаль Ньюэлла
            a, b = verts[f[i]], verts[f[(i + 1) % len(f)]]
            n[0] += (a[1] - b[1]) * (a[2] + b[2])
            n[1] += (a[2] - b[2]) * (a[0] + b[0])
            n[2] += (a[0] - b[0]) * (a[1] + b[1])
        ax = max(range(3), key=lambda i: abs(n[i]))
        ia, ib = [i for i in range(3) if i != ax]
        for vi in f:
            out.append((verts[vi][ia] * 0.25, verts[vi][ib] * 0.25))
    return out


def pan_uv2(faces):
    """UV2: каждая грань правильным многоугольником в своей ячейке сетки листа, острова не перекрываются"""
    n = len(faces)
    g = max(1, int(math.ceil(math.sqrt(n))))
    cell = 1.0 / g
    out = []
    for fi, f in enumerate(faces):
        cx, cy = (fi % g + 0.5) * cell, (fi // g + 0.5) * cell
        m = len(f)
        r = cell * 0.4
        for k in range(m):
            a = 2.0 * math.pi * k / m + math.pi / m
            out.append((cx + r * math.cos(a), cy + r * math.sin(a)))
    return out
# <<< pantograph-math


# >>> scale-math
# Масштаб модели и эталонные плоскости: чистая математика без bpy (проверяется tools/test_scale_tools.py; ATTN_24 §24.17).
# Опорные размеры: известная величина (мм модели H0 или метры прототипа) переводится в единицы игры через UNIT_MM и PROTO_M_PER_UNIT (блок pantograph-math).
SCALE_PRESETS = {   # ключ: (подпись, значение в мм модели H0, единица, пояснение). Значения: NEM 110/310 (H0, колея 16.5 мм), NEM 311, NEM 303
    "GAUGE": ("Колея 16.5 мм (рельсы: внутренние грани)", 16.5, "MM", "Расстояние между внутренними гранями головок рельсов (NEM 110); у модели это расстояние между центрами колёс одной оси: допущение эталона"),
    "BUFFER": ("Высота оси буфера 12.2 мм над головкой рельса (NEM 303)", 12.2, "MM", "От центра буфера до головки рельса (допуск ±0.5 мм)"),
    "BUF_SPACING": ("Расстояние между центрами буферов 20.0 мм (NEM 303, ±0.2)", 20.0, "MM", "По ширине, между центрами левого и правого буфера (по X): источник «Буферы: расстояние (авто)» или две вершины"),
    "ENV_WIDTH": ("Предельная ширина габарита B1 40 мм (NEM 301)", 40.0, "MM", "Максимум габарита, модель обычно уже (кузов до 34..36 мм по группам). Берите, если измеряете самое широкое место, равное пределу"),
    "ENV_HEIGHT": ("Предельная высота габарита H4 55 мм над рельсом (NEM 301)", 55.0, "MM", "Максимум габарита над головкой рельса, включая сложенный пантограф. Измерять от уровня рельса: две вершины по вертикали"),
    "WHEEL_B": ("Колёсная пара внутри B: 14.3..14.5 мм (берётся 14.4)", 14.4, "MM", "Расстояние между внутренними (тыльными) гранями ободов колёс (NEM 310, 311)"),
    "WHEEL_FLANGE": ("Колёсная пара по гребням B+2T: 15.7..16.3 мм (берётся 16.0)", 16.0, "MM", "B = 14.4 плюс два гребня T = 0.7..0.9 мм (NEM 310): измерять между внешними сторонами гребней у начала гребня"),
    "WHEEL_RIM": ("Колёсная пара по ободам B+2N: не меньше 20.0 мм", 20.0, "MM", "B = 14.4 плюс два обода N не меньше 2.8 мм (NEM 310): у модели с шире ободом размер больше"),
}


def scale_target_units(value, unit):
    """Известный размер в единицах игры. unit: MM (мм модели H0) или M (метры прототипа)"""
    if value <= 0:
        raise ValueError("известный размер должен быть больше нуля")
    if unit == "MM":
        return value / UNIT_MM
    if unit == "M":
        return value / PROTO_M_PER_UNIT
    raise ValueError("единица: MM или M")


def scale_factor(measured, target):
    """Во сколько раз масштабировать модель, чтобы измеренный размер стал равен целевому"""
    if measured <= 1e-9:
        raise ValueError("измеренный размер равен нулю: нечего масштабировать")
    return target / measured


def scale_describe(units):
    """(мм модели H0, метры прототипа) для размера в единицах игры"""
    return units * UNIT_MM, units * PROTO_M_PER_UNIT


def buffer_span(buffer_xs):
    """Расстояние между центрами буферов по ширине: размах центров по X (нужно не меньше двух разных положений)"""
    if len(buffer_xs) < 2 or max(buffer_xs) - min(buffer_xs) < 1e-6:
        raise ValueError("нужно не меньше двух буферов на разных X")
    return max(buffer_xs) - min(buffer_xs)


def buffer_rail_height(buffer_zs, wheel_bottoms):
    """Высота центра буфера над рельсом по модели: средняя Z центров буферов минус самая низкая Z колёс (низ круга катания лежит на рельсе)"""
    if not buffer_zs:
        raise ValueError("нет буферов")
    if not wheel_bottoms:
        raise ValueError("нет колёс")
    return sum(buffer_zs) / len(buffer_zs) - min(wheel_bottoms)


def ref_grid(width, length, step, z):
    """Сетка плоскости: (вершины, грани) прямоугольника width по X и length по Y с центром в нуле на высоте z, клетки step. Грани вверх"""
    nx = max(1, int(round(width / step)))
    ny = max(1, int(round(length / step)))
    verts = [(-width / 2.0 + width * i / nx, -length / 2.0 + length * j / ny, z) for j in range(ny + 1) for i in range(nx + 1)]
    faces = [(j * (nx + 1) + i, j * (nx + 1) + i + 1, (j + 1) * (nx + 1) + i + 1, (j + 1) * (nx + 1) + i) for j in range(ny) for i in range(nx)]
    return verts, faces
# <<< scale-math


def _rows(m):
    return [[float(m[r][c]) for c in range(4)] for r in range(4)]


def _sample_worlds(scene, objs, frames, body_inv):
    """Матрицы объектов относительно кузова на заданных кадрах (с учётом всех родителей и анимации)"""
    out = {o.name: [] for o in objs}
    for f in frames:
        scene.frame_set(f)
        dg = bpy.context.evaluated_depsgraph_get()
        for o in objs:
            out[o.name].append(_rows(body_inv @ o.evaluated_get(dg).matrix_world))
    return out


MODEL_COLLECTION = "MODEL"


def _geometry_of(part):
    """Меши, которые едут вместе с деталью: она сама (если меш) и потомки без собственной анимации
    (потомок с анимацией со своим поддеревом это отдельная деталь привода)"""
    out = [part] if part.type == "MESH" else []

    def walk(o):
        for c in o.children:
            if is_animated(c):
                continue
            if c.type == "MESH":
                out.append(c)
            walk(c)
    walk(part)
    return out


def _label(obj):
    """Имя для копии: у меша от импорта (имя_DD17_0 внутри пустышки) берём имя пустышки-родителя, если меш в ней один"""
    p = obj.parent
    if p is not None and p.type == "EMPTY" and sum(1 for c in p.children if c.type == "MESH") == 1:
        return p.name
    return obj.name


def _model_collection(scene):
    c = bpy.data.collections.get(MODEL_COLLECTION)
    if c is None:
        c = bpy.data.collections.new(MODEL_COLLECTION)
    if not c.users:
        scene.collection.children.link(c)
    return c


def _join(context, objs):
    """Склеивает объекты в первый (его имя и origin остаются); меши и материалы объединяются"""
    if len(objs) == 1:
        return objs[0]
    with context.temp_override(active_object=objs[0], selected_editable_objects=list(objs), selected_objects=list(objs)):
        bpy.ops.object.join()
    return objs[0]


def _adopt(obj, parent):
    """Делает obj потомком parent с сохранением мирового положения, без смещения родителя в matrix_parent_inverse"""
    bpy.context.view_layer.update()
    mw = obj.matrix_world.copy()
    obj.parent = parent
    obj.matrix_parent_inverse = Matrix.Identity(4)
    obj.matrix_world = mw


def _world_mesh(src, world, shift=(0.0, 0.0, 0.0)):
    """Копия данных меша, переведённая матрицей world (4x4, строки), с вычитанием сдвига из переноса"""
    rows = [list(world[r][:3]) + [world[r][3] - shift[r]] for r in range(3)] + [[0.0, 0.0, 0.0, 1.0]]
    m = Matrix(rows)
    mesh = src.data.copy()
    mesh.transform(m)
    if m.determinant() < 0:
        mesh.flip_normals()
    return mesh


def bake_drive_cycle(context, body, wheel, parts, cycle_id):
    """Привод колеса: детали пересобираются чистыми детьми кузова (в покое без поворота и масштаба), движение запекается
    в замкнутый цикл на один оборот эталонного колеса, одним действием mech_<cycle_id> (по слоту на деталь).
    Деталь это анимированный объект: меш или пустышка-шарнир с мешами внутри (меши детали склеиваются в один, origin в шарнире).
    Оборот берётся по самому колесу: n = 360 / шаг за кадр. Рост кадра = движение вперёд (нос +Y); если исходная анимация
    крутит назад, порядок кадров разворачивается. Исходные объекты не меняются. Возвращает (ошибка или None, строки отчёта)"""
    scene = context.scene
    items = []

    def info(lv, tx):
        items.append((lv, tx, None))

    if "slots" not in bpy.types.Action.bl_rna.properties:
        return "Нужен Blender 4.4 или новее: одно действие на несколько объектов (слоты действия)", items
    if not re.match(r"^[a-z][a-z0-9_]*$", cycle_id or ""):
        return "Id цикла: a-z, 0-9, _, начинается с буквы", items
    if wheel is None or wheel == body or not is_animated(wheel):
        return "Активным должно быть колесо с анимацией оборота (остальное выделение это детали привода)", items
    if wheel is not None and wheel.get("ec_cycle"):
        return "Активное колесо это результат прежнего запуска (drv_*): возьмите колесо из исходной модели (SRC)", items
    sel = [o for o in parts if o != wheel and o != body]
    made_before = [o.name for o in sel if o.get("ec_cycle")]
    if made_before:
        info("WARN", "В выделении есть результат прежнего запуска (%s): он пропущен и будет заменён. Выделяйте исходные детали из SRC" % ", ".join(made_before[:4]))
    sel = [o for o in sel if not o.get("ec_cycle")]
    parts = [o for o in sel if is_animated(o)]
    if not parts:
        return "Выделите детали привода (шатуны, дышла, парораспределение), активным сделайте колесо", items
    bad = [o.name for o in parts if o.type not in {"MESH", "EMPTY"}]
    if bad:
        return "Деталь привода это меш или пустышка с мешами: %s" % ", ".join(bad), items
    geos = {o.name: _geometry_of(o) for o in parts}
    empty = [n for n, g in geos.items() if not g]
    if empty:
        return "Нет мешей внутри: %s" % ", ".join(empty), items
    covered = {g.name for lst in geos.values() for g in lst}
    stray = [o.name for o in sel if not is_animated(o) and o.name not in covered]
    if stray:
        info("WARN", "Выделено, но не входит ни в одну деталь привода (пропущено): %s" % ", ".join(stray))
    shared = {}
    for n, lst in geos.items():
        for g in lst:
            shared.setdefault(g.name, []).append(n)
    twice = [g for g, ns in shared.items() if len(ns) > 1]
    if twice:
        return "Меш входит в две детали: %s" % ", ".join(twice), items

    rng = [a.frame_range for o in [wheel] + parts for a in object_actions(o)]
    f0 = int(math.floor(min(r[0] for r in rng) + 1e-6))
    f1 = int(math.ceil(max(r[1] for r in rng) - 1e-6))
    n_src = f1 - f0 + 1
    all_geo = [g for lst in geos.values() for g in lst]
    saved = scene.frame_current
    try:
        scene.frame_set(f0)
        body_inv = body.matrix_world.inverted()
        ref = _sample_worlds(scene, [wheel], [f0, f0 + 1], body_inv)[wheel.name]
        step, axis_x = wheel_step(ref[0], ref[1])
        if axis_x < 0.9:
            return ("Колесо '%s' вращается не вокруг оси X (|ось X| = %.2f). Нос модели должен смотреть в +Y, колёсные пары лежать "
                    "осью вдоль X: проверьте ориентацию корня исходной модели" % (wheel.name, axis_x)), items
        period = cycle_period(step)
        if period is None:
            return "Колесо '%s' поворачивается на %.3f° за кадр: оборот не укладывается в целое число кадров" % (wheel.name, step), items
        order = cycle_order(n_src, period, step > 0)
        if order is None:
            return "Анимация короче оборота: %d кадров, нужно %d (колесо '%s', %.3f° за кадр)" % (n_src, period, wheel.name, step), items
        if n_src != period:
            info("WARN", "В анимации %d кадров, оборот колеса %d: лишние кадры отброшены" % (n_src, period))
        worlds = _sample_worlds(scene, parts, [f0 + i for i in range(period)], body_inv)
        geo_w = _sample_worlds(scene, all_geo, [f0], body_inv)
        tracks = []
        for o in parts:
            tr = track_from_worlds([worlds[o.name][i] for i in order])
            if tr["scale_dev"] > 1e-3:
                info("WARN", "%s: масштаб меняется в анимации (на %.3f), в цикл он не переносится" % (o.name, tr["scale_dev"]))
            if tr["skew"] > 1e-3:
                info("WARN", "%s: оси перекошены (родитель с неравномерным масштабом): форма в покое может отличаться" % o.name)
            for g in geos[o.name]:
                if g.modifiers:
                    info("WARN", "%s: модификаторы не переносятся (берутся данные меша)" % g.name)
            tracks.append(tr)
    except ValueError as e:
        return "Нулевой масштаб у детали: %s" % e, items
    finally:
        scene.frame_set(saved)

    roles, seen = [], set()
    for o in parts:
        r = drive_role(o.name)
        k = 2
        while r in seen:
            r = "%s_%d" % (drive_role(o.name), k)
            k += 1
        seen.add(r)
        roles.append(r)

    # повторный запуск: прежний результат этого цикла заменяется
    for o in list(bpy.data.objects):
        if o.get("ec_cycle") == cycle_id:
            bpy.data.objects.remove(o, do_unlink=True)
    act_name = "mech_" + cycle_id
    old = bpy.data.actions.get(act_name)
    if old is not None and old.users == 0:
        bpy.data.actions.remove(old)
    for r in roles:
        if bpy.data.objects.get(r) is not None:
            return "Объект '%s' уже есть в файле (не от этого инструмента): переименуйте или удалите" % r, items

    coll = body.users_collection[0] if body.users_collection else scene.collection
    act = bpy.data.actions.new(act_name)
    edit = bpy.context.preferences.edit
    prev_interp = edit.keyframe_new_interpolation_type
    edit.keyframe_new_interpolation_type = "LINEAR"
    try:
        for o, r, tr in zip(parts, roles, tracks):
            t0 = tr["loc"][0]
            made = []
            for k, g in enumerate(geos[o.name]):
                ob = bpy.data.objects.new("%s_%d" % (r, k), _world_mesh(g, geo_w[g.name][0], t0))
                coll.objects.link(ob)
                made.append(ob)
            new = _join(context, made)
            new.name = r
            new.data.name = r
            new.parent = body
            new["role"] = r
            new["ec_cycle"] = cycle_id
            new["mech_id"] = cycle_id
            new.rotation_mode = "QUATERNION"
            ad = new.animation_data_create()
            slot = act.slots.new(id_type="OBJECT", name=new.name)
            ad.action = act
            ad.action_slot = slot
            for k in range(period + 1):
                new.location = tr["loc"][k]
                new.rotation_quaternion = tr["quat"][k]
                new.keyframe_insert("location", frame=f0 + k)
                new.keyframe_insert("rotation_quaternion", frame=f0 + k)
            new.location = t0
            new.rotation_quaternion = (1.0, 0.0, 0.0, 0.0)
    finally:
        edit.keyframe_new_interpolation_type = prev_interp
    fixed = set_linear(act)   # настройка по умолчанию на keyframe_insert не всегда действует (в Blender 5 нет): ставим явно
    if fixed:
        items.append(("INFO", "Интерполяция Linear выставлена у %d ключей" % fixed, None))
    if scene.frame_end < f0 + period:
        scene.frame_end = f0 + period
    scene.frame_set(saved)
    info("INFO", "Колесо '%s': %.3f° за кадр, оборот %d кадров; кадры цикла %d..%d, последний замыкающий" % (wheel.name, step, period, f0, f0 + period))
    info("INFO", "Рост кадра = движение вперёд%s" % (" (исходный порядок кадров развёрнут)" if step > 0 else ""))
    info("INFO", "Создано деталей: %d, действие '%s': %s" % (len(parts), act_name, ", ".join(roles)))
    info("INFO", "Origin детали в точке её шарнира (у пустышки это её положение): проверьте на кадре 0 и 24")
    info("INFO", "Обе стороны одной детали движутся синфазно: если на колёсной паре пальцы кривошипа сдвинуты на 90°, "
         "делите деталь на левую и правую до запекания")
    return None, items


def static_copies(context, meshes, to_center):
    """Чистые копии мешей в позе текущего кадра: данные в мировых координатах, трансформ нулевой, без родителей и анимации.
    to_center: origin в центр габарита (для колёсных пар: центр оси). Возвращает объекты в коллекции MODEL"""
    scene = context.scene
    coll = _model_collection(scene)
    dg = bpy.context.evaluated_depsgraph_get()
    out = []
    for src in meshes:
        world = _rows(src.evaluated_get(dg).matrix_world)
        name = drive_role(_label(src), prefix="")
        other = bpy.data.objects.get(name)
        if other is not None and other.get("ec_copy") is None:
            other.name = name + "_src"      # имя нужно копии: id зоны покраски строится из имени узла
        ob = bpy.data.objects.new(name, _world_mesh(src, world))
        coll.objects.link(ob)
        ob.data.name = ob.name
        if to_center and ob.data.vertices:
            cs = [v.co for v in ob.data.vertices]
            c = Vector([(min(p[i] for p in cs) + max(p[i] for p in cs)) / 2 for i in range(3)])
            ob.data.transform(Matrix.Translation(-c))
            ob.location = c
        ob["ec_copy"] = "copy"
        out.append(ob)
    return out


def _box(verts, faces, cx, cy, cz, sx, sy, sz):
    k = len(verts)
    for dx in (-0.5, 0.5):
        for dy in (-0.5, 0.5):
            for dz in (-0.5, 0.5):
                verts.append((cx + dx * sx, cy + dy * sy, cz + dz * sz))
    for f in ((0, 1, 3, 2), (4, 6, 7, 5), (0, 4, 5, 1), (2, 3, 7, 6), (0, 2, 6, 4), (1, 5, 7, 3)):
        faces.append(tuple(k + i for i in f))


def _cylinder_x(verts, faces, x0, x1, cy, cz, radius, n=32):
    """Цилиндр с осью вдоль X: кольца на x0 и x1, центр (cy, cz) в осях Y, Z"""
    k = len(verts)
    for x in (x0, x1):
        for i in range(n):
            a = 2 * math.pi * i / n
            verts.append((x, cy + radius * math.cos(a), cz + radius * math.sin(a)))
    for i in range(n):
        j = (i + 1) % n
        faces.append((k + i, k + j, k + n + j, k + n + i))
    faces.append(tuple(k + i for i in range(n - 1, -1, -1)))
    faces.append(tuple(k + n + i for i in range(n)))


def make_refs(scene, buffer_h, wheel_d, ys, gauge=GAUGE):
    """Эталон (коллекция EC_ref, в экспорт не входит): два рельса-бокса 0.1 x 25 x 0.25 с внутренними гранями на расстоянии gauge,
    верх рельса на Z = -buffer_h; колёсные пары (два колеса и ось) диаметром wheel_d, колёса в центрах колеи (x = ±gauge/2),
    низ колеса на головке рельса. Возвращает (число рельсов, число колёсных пар)"""
    col = bpy.data.collections.get(REF_COLLECTION) or bpy.data.collections.new(REF_COLLECTION)
    if col.name not in scene.collection.children:
        scene.collection.children.link(col)
    for o in list(col.objects):   # только созданное этой кнопкой: чужие объекты в EC_ref (рамы, детали) не трогаются
        if o.name.startswith(("EC_ref_rail_", "EC_ref_wheelset_")):
            bpy.data.objects.remove(o, do_unlink=True)

    def new_obj(name, verts, faces):
        me = bpy.data.meshes.new(name + "_mesh")
        me.from_pydata(verts, [], faces)
        me.update()
        ob = bpy.data.objects.new(name, me)
        ob.display_type = "WIRE"
        ob.hide_render = True
        col.objects.link(ob)
        return ob

    for name, side in (("EC_ref_rail_L", -1), ("EC_ref_rail_R", 1)):
        v, f = [], []
        _box(v, f, side * (gauge / 2.0 + RAIL_W / 2.0), 0.0, -buffer_h - RAIL_H / 2.0, RAIL_W, RAIL_LEN, RAIL_H)
        new_obj(name, v, f)
    r = wheel_d / 2.0
    for k, y in enumerate(ys):
        v, f = [], []
        cz = r - buffer_h
        for side in (-1, 1):
            _cylinder_x(v, f, side * gauge / 2.0 - WHEEL_T / 2.0, side * gauge / 2.0 + WHEEL_T / 2.0, y, cz, r)
        _cylinder_x(v, f, -gauge / 2.0, gauge / 2.0, y, cz, min(AXLE_R, r * 0.5), 16)
        new_obj("EC_ref_wheelset_%d" % k, v, f)
    return 2, len(ys)


def add_buffer_empties(scene):
    """Пустышка buffer_1 на оси буфера (Z=0, по центру X, нос кузова по Y), ребёнком кузова. Если роль buffer* уже есть, ничего не создаёт.
    Возвращает (созданные имена, текст ошибки или None)"""
    bodies = find_body(scene)
    if len(bodies) != 1:
        return [], "Нужен ровно один объект с role = body"
    body = bodies[0]
    have = {role_of(o) for o in export_set(body)}
    if any(r and r.startswith("buffer") for r in have):
        return [], None
    hi_y = -1e9
    for o in export_set(body):
        if o.type == "MESH":
            a, b = world_bbox(o)
            hi_y = max(hi_y, b[1])
    if hi_y < -1e8:
        return [], "В модели нет мешей"
    e = bpy.data.objects.new("Buffer_1", None)
    e.empty_display_type = "SPHERE"
    e.empty_display_size = 0.15
    (body.users_collection[0] if body.users_collection else scene.collection).objects.link(e)   # в коллекции кузова: иначе в Outliner они серые
    e.parent = body
    e.matrix_parent_inverse = body.matrix_world.inverted()
    e.location = (0.0, hi_y, 0.0)
    e["role"] = "buffer_1"
    return [e.name], None


# ---------------------------------------------------------------- Пантограф (ATTN_24 §24.16): детали, роли, ключи подъёма

PAN_PROP = "ec_pantograph"            # номер пантографа на каждом созданном объекте: по нему детали находятся и заменяются
PAN_ROLE_RE = re.compile(r"^pantograph(?:_(lower|upper|head))?(?:_([fr]))?_(\d+)$")


def object_fcurves(obj, action):
    """Кривые действия, относящиеся к этому объекту: у многослотового действия (Blender 4.4+) только его слот, иначе все"""
    ad = obj.animation_data
    slot = getattr(ad, "action_slot", None) if ad is not None else None
    if slot is None:
        return list(iter_fcurves(action))
    out = []
    try:
        for layer in action.layers:
            for strip in layer.strips:
                for cb in strip.channelbags:
                    if cb.slot_handle == slot.handle:
                        out.extend(cb.fcurves)
    except (AttributeError, RuntimeError, TypeError):
        return list(iter_fcurves(action))
    return out


def pan_objects(n):
    return [o for o in bpy.data.objects if o.get(PAN_PROP) == n]


def pan_material(name):
    mat = bpy.data.materials.get(name)
    if mat is not None:
        return mat
    mat = bpy.data.materials.new(name)
    _set_attrs(mat, use_nodes=True)
    nt = mat.node_tree
    bsdf = next((nd for nd in nt.nodes if nd.type == "BSDF_PRINCIPLED"), None)
    if bsdf is not None:
        col = PAN_COLORS[name]
        bsdf.inputs["Base Color"].default_value = col
        bsdf.inputs["Roughness"].default_value = 0.55
        if "Metallic" in bsdf.inputs:
            bsdf.inputs["Metallic"].default_value = 0.6 if name.startswith("metal_") else 0.0
    _set_attrs(mat, diffuse_color=PAN_COLORS[name])
    return mat


def pan_auto_roof(scene, body):
    """Верх модели по Z в осях кузова: самый высокий меш, кроме деталей пантографов. None, если мешей нет"""
    top = None
    inv = body.matrix_world.inverted()
    for o in export_set(body):
        if o.type != "MESH" or o.get(PAN_PROP) is not None or o.name in (INS_MESH, LET_MESH):
            continue
        z = (inv @ world_bbox(o)[1]).z
        top = z if top is None else max(top, z)
    return top


def remove_pantograph(n):
    """Убирает детали пантографа n, их меши и действие mech_pantograph_<n>. Возвращает число объектов"""
    objs = pan_objects(n)
    meshes = [o.data for o in objs if o.type == "MESH"]
    for o in objs:
        bpy.data.objects.remove(o, do_unlink=True)
    for me in meshes:
        if me.users == 0:
            bpy.data.meshes.remove(me)
    act = bpy.data.actions.get("mech_pantograph_%d" % n)
    if act is not None and act.users == 0:
        bpy.data.actions.remove(act)
    return len(objs)


def pan_bake_keys(scene, n, p, objs, frames, segments=4):
    """Ключи подъёма: одно действие mech_pantograph_<n> на все подвижные детали (слоты действия, Blender 4.4+), кадры от 0 до frames, поза покоя на
    кадре 0, интерполяция Linear. Двигаются только повороты (положение детали в осях родителя постоянно): нижний рычаг качается, верхний
    доворачивается, полоз компенсирует и остаётся горизонтальным. objs: {ключ: объект}. Возвращает текст ошибки или None"""
    if "slots" not in bpy.types.Action.bl_rna.properties:
        return "Ключи подъёма нужны Blender 4.4 или новее (слоты действия): детали созданы без анимации"
    name = "mech_pantograph_%d" % n
    moving = {k: o for k, o in objs.items() if k != "base"}
    for o in moving.values():
        if o.animation_data is not None:
            o.animation_data_clear()
    old = bpy.data.actions.get(name)
    if old is not None:
        if old.users:
            return "Действие '%s' занято другим объектом: переименуйте его" % name
        bpy.data.actions.remove(old)
    locs = pan_rest_locals(p)
    kfs = pan_keyframes(p, frames, segments)
    act = bpy.data.actions.new(name)
    edit = bpy.context.preferences.edit
    prev = edit.keyframe_new_interpolation_type
    edit.keyframe_new_interpolation_type = "LINEAR"
    try:
        for key, ob in moving.items():
            ob.rotation_mode = "QUATERNION"
            ob.location = locs[key]
            ad = ob.animation_data_create()
            slot = act.slots.new(id_type="OBJECT", name=ob.name)
            ad.action = act
            ad.action_slot = slot
            for frame, rots in kfs:
                ob.rotation_quaternion = pan_quat_x(rots[key])
                ob.keyframe_insert("rotation_quaternion", frame=frame)
            ob.rotation_quaternion = (1.0, 0.0, 0.0, 0.0)
    finally:
        edit.keyframe_new_interpolation_type = prev
    set_linear(act)
    if scene.frame_end < int(math.ceil(frames)):
        scene.frame_end = int(math.ceil(frames))
    scene.frame_set(int(kfs[0][0]))   # поза покоя на экране и на экспорте
    return None


def make_pantograph(context, s):
    """Строит пантограф по настройкам панели: детали вложены цепочкой (основание в кузове, нижний рычаг в основании, верхний в нижнем, полоз в верхнем),
    роли, origin в шарнирах, поза покоя, ключи подъёма (если включены). Возвращает (текст ошибки или None, строки отчёта)"""
    scene = context.scene
    bodies = find_body(scene)
    if len(bodies) != 1:
        return "Нужен ровно один объект с role = body", []
    body = bodies[0]
    n = int(s.pan_n)
    roof = s.pan_roof_z if abs(s.pan_roof_z) > 1e-6 else pan_auto_roof(scene, body)
    if roof is None:
        return "В модели нет мешей: нечего брать за крышу, задайте «Верх крыши Z»", []
    try:
        p = pan_params(kind=s.pan_kind, system=s.pan_system, n=n, y0=s.pan_y0, roof_z=roof, base_h=s.pan_base_h,
                       work_rail=s.pan_work_rail, buffer_h=s.buffer_h, knee=int(s.pan_knee), a_work_deg=s.pan_a_work, arm_len=s.pan_arm_len)
    except ValueError as e:
        return str(e), []
    parts = pan_build(p)
    for pt in parts.values():
        other = bpy.data.objects.get(pt["role"])
        if other is not None and other.get(PAN_PROP) != n:
            return "Объект '%s' уже есть в файле (не от этого инструмента): переименуйте или удалите" % pt["role"], []
    remove_pantograph(n)
    coll = body.users_collection[0] if body.users_collection else scene.collection
    made = {}
    for key, pt in parts.items():   # порядок ключей: родитель раньше ребёнка
        m = pt["mesh"]
        me = bpy.data.meshes.new(pt["role"])
        me.from_pydata(m.verts, [], m.faces)
        me.update()
        for mn in m.mats:
            me.materials.append(pan_material(mn))
        for poly, mi in zip(me.polygons, m.fmat):
            poly.material_index = mi
        for uv_name, uvs in (("UV1", pan_uv1(m.verts, m.faces)), ("UV2", pan_uv2(m.faces))):
            layer = me.uv_layers.new(name=uv_name)
            layer.data.foreach_set("uv", [c for uv in uvs for c in uv])
        ob = bpy.data.objects.new(pt["role"], me)
        coll.objects.link(ob)
        ob.parent = made[pt["parent"]] if pt["parent"] else body   # matrix_parent_inverse единичная: location это положение в осях родителя
        ob.location = pt["local"] if pt["parent"] else pt["origin"]
        ob["role"] = pt["role"]
        ob[PAN_PROP] = n
        ob["ec_pan_key"] = key
        if pt["moving"]:
            ob.rotation_mode = "QUATERNION"
            ob["ec_compound"] = "pantograph_%d" % n   # составной механизм: одно действие mech_pantograph_<n> на все подвижные детали
            ob["mech_id"] = "pantograph_%d" % n
        if key == "base":
            ob["ec_pan"] = json.dumps(p)
        made[key] = ob
    items = pan_report(p, parts)
    items.append(("INFO", "Детали (цепочка: %s): %s." % ("кузов > основание > нижний рычаг > верхний рычаг > полоз" if p["kind"] == "SINGLE" else
                                                         "кузов > основание > нижние рычаги > верхние рычаги, полоз у переднего верхнего",
                                                         ", ".join(pt["role"] for pt in parts.values()))))
    items = [(it[0], it[1], None) for it in items]
    if s.pan_keys:
        err = pan_bake_keys(scene, n, p, made, s.mech_frames)
        if err:
            items.append(("WARN", err, None))
        else:
            items.append(("INFO", "Действие mech_pantograph_%d: кадры 0..%d, поза покоя на кадре 0, рабочая на последнем; Id механизма pantograph_%d." % (n, s.mech_frames, n), None))
            items.append(("INFO", "Паспорт: MechanismConfig id = &\"pantograph_%d\", actuator = ANIM (anim_name по умолчанию mech_pantograph_%d), duration 2..4 с; ось и ход не нужны." % (n, n), None))
    else:
        items.append(("INFO", "Ключи не созданы (выключена галка): кнопка «Ключи подъёма» поставит их по параметрам основания.", None))
    return None, items


def pan_rekey(context, n, frames):
    """Заново ставит родителей, положение и ключи деталей пантографа n по параметрам основания (ec_pan). Сдвигать пантограф по крыше можно просто
    основанием: остальные детали его дети. Возвращает (ошибка, строки)"""
    objs = {o.get("ec_pan_key"): o for o in pan_objects(n) if isinstance(o.get("ec_pan_key"), str)}
    base = objs.get("base")
    if base is None or not isinstance(base.get("ec_pan"), str):
        return "Пантограф %d не найден (нет основания с параметрами ec_pan): создайте его кнопкой «Создать пантограф»" % n, []
    try:
        p = json.loads(base["ec_pan"])
    except ValueError:
        return "Параметры ec_pan основания не читаются", []
    missing = [k for k in pan_part_keys(p) if k not in objs]
    if missing:
        return "Нет деталей: %s. Создайте пантограф заново" % ", ".join(pan_role(k, n) for k in missing), []
    par = pan_parents(p)
    locs = pan_rest_locals(p)
    for key in pan_part_keys(p):
        if key != "base":
            objs[key].parent = objs[par[key]]
            objs[key].location = locs[key]
    err = pan_bake_keys(context.scene, n, p, objs, frames)
    if err:
        return err, []
    return None, [("INFO", "Родители и ключи mech_pantograph_%d переставлены по параметрам основания." % n, None)]


def check_pantographs(objs, buffer_h):
    """Проверка пантографов (роли pantograph*): схема ролей, набор деталей, габарит сложенного по NEM 301, рабочая высота по NEM 202.
    Возвращает [(уровень, текст, имя объекта|None)]; вызывается на кадре покоя"""
    out = []
    groups = {}
    for o in objs:
        r = role_of(o) or ""
        if not r.startswith("pantograph"):
            continue
        m = PAN_ROLE_RE.match(r)
        if not m:
            out.append(("WARN", "Объект '%s': роль '%s' не по схеме pantograph[_lower|_upper|_head][_f|_r]_<n> (ATTN_24 §24.4)." % (o.name, r), o.name))
            continue
        groups.setdefault(int(m.group(3)), []).append(((m.group(1) or "base") + ("_" + m.group(2) if m.group(2) else ""), o))
    for n, lst in sorted(groups.items()):
        kinds = {k.split("_")[0] for k, _ in lst}
        if "head" not in kinds:
            out.append(("WARN", "Пантограф %d: нет полоза pantograph_head_%d, высоту контакта проверить нельзя." % (n, n), None))
        if kinds - {"base"} and not {"lower", "upper"} <= kinds:
            out.append(("WARN", "Пантограф %d: нет рычагов pantograph_lower_%d и pantograph_upper_%d." % (n, n, n), None))
        boxes = [world_bbox(o) for _, o in lst if o.type == "MESH"]
        if boxes:
            top = max(b[1][2] for b in boxes) + buffer_h
            width = max(b[1][0] for b in boxes) - min(b[0][0] for b in boxes)
            out.append(("INFO", "Пантограф %d в покое: верх %.1f мм модели над рельсом (NEM 301, H4: %.0f), ширина %.1f мм (B2: %.0f)." %
                        (n, top / NEM_MM, NEM_ENV_H / NEM_MM, width / NEM_MM, NEM_ENV_W / NEM_MM), None))
            if top > NEM_ENV_H + 0.005:
                out.append(("WARN", "Пантограф %d в покое выше габарита NEM 301 (H4 %.0f мм над рельсом): верх %.1f мм. Все части, и сложенный пантограф, должны быть внутри." %
                            (n, NEM_ENV_H / NEM_MM, top / NEM_MM), None))
            if width > NEM_ENV_W + 0.005:
                out.append(("WARN", "Пантограф %d в покое шире габарита NEM 301 (B2 %.0f мм): ширина %.1f мм." % (n, NEM_ENV_W / NEM_MM, width / NEM_MM), None))
        base = next((o for k, o in lst if k == "base"), None)
        lower_key, lower = next(((k, o) for k, o in lst if k in ("lower", "lower_f")), (None, None))
        pj = base.get("ec_pan") if base is not None else None
        if lower is None or not isinstance(pj, str):
            continue
        try:
            p = json.loads(pj)
        except ValueError:
            continue
        cur = {}
        for act in object_actions(lower):
            for fc in object_fcurves(lower, act):
                if fc.data_path == "rotation_quaternion" and len(fc.keyframe_points) > 1:
                    cur[fc.array_index] = fc.keyframe_points[-1].co[1]
        if 0 in cur and 1 in cur:
            dphi = 2.0 * math.atan2(cur[1], cur[0])
            work = pan_contact_z_from_lower(p, dphi, 1 if lower_key == "lower_f" else None) + buffer_h
            out.append(("INFO", "Пантограф %d, рабочее положение: контакт на %.1f мм модели над рельсом (NEM 201: провод %.0f..%.0f, NEM 202: рабочая зона %.0f..%.0f)." %
                        (n, work / NEM_MM, NEM_WIRE[0] / NEM_MM, NEM_WIRE[2] / NEM_MM, NEM_WORK[0] / NEM_MM, NEM_WORK[1] / NEM_MM), None))
            if not NEM_WORK[0] - 0.005 <= work <= NEM_WORK[1] + 0.005:
                out.append(("WARN", "Пантограф %d: рабочая высота контакта %.1f мм вне рабочей зоны NEM 202 (%.0f..%.0f мм)." %
                            (n, work / NEM_MM, NEM_WORK[0] / NEM_MM, NEM_WORK[1] / NEM_MM), None))
    return out


# ---------------------------------------------------------------- Эталонные плоскости и масштаб модели (ATTN_24 §24.17)

PLANE_NAMES = (("EC_ref_plane_zero", (0.10, 0.45, 1.0, 0.22)), ("EC_ref_plane_rail", (0.15, 0.85, 0.30, 0.22)), ("EC_ref_plane_legacy", (1.0, 0.55, 0.10, 0.22)))


def make_ref_planes(scene, buffer_h, width, length, step=1.0, legacy=True):
    """Видимые плоскости с сеткой (коллекция EC_ref, в экспорт не входят, выбрать мышью нельзя): EC_ref_plane_zero на Z=0 (ось буферов, нулевая
    точка модели), EC_ref_plane_rail на Z=-buffer_h (головка рельса) и, пока legacy, EC_ref_plane_legacy на Z=-LEGACY_BUFFER_H (прежняя высота 1.061,
    для моделей, ещё не переделанных под 1.22). Клетка сетки step единиц (1 единица = 10 мм модели). Возвращает число плоскостей"""
    col = bpy.data.collections.get(REF_COLLECTION) or bpy.data.collections.new(REF_COLLECTION)
    if col.name not in scene.collection.children:
        scene.collection.children.link(col)
    for o in list(bpy.data.objects):
        if o.name.startswith("EC_ref_plane_"):
            me = o.data
            bpy.data.objects.remove(o, do_unlink=True)
            if me is not None and me.users == 0:
                bpy.data.meshes.remove(me)
    zs = (0.0, -buffer_h) + ((-LEGACY_BUFFER_H,) if legacy else ())
    for (name, color), z in zip(PLANE_NAMES, zs):
        verts, faces = ref_grid(width, length, step, z)
        me = bpy.data.meshes.new(name + "_mesh")
        me.from_pydata(verts, [], faces)
        me.update()
        mat = bpy.data.materials.get(name + "_mat") or bpy.data.materials.new(name + "_mat")
        _set_attrs(mat, diffuse_color=color)
        me.materials.append(mat)
        ob = bpy.data.objects.new(name, me)
        col.objects.link(ob)
        _set_attrs(ob, display_type="SOLID", show_wire=True, show_transparent=True, hide_render=True, hide_select=True)
        _set_attrs(ob, visible_shadow=False)
    return len(zs)


def scale_measure(context, s):
    """Измеренный размер в единицах игры по источнику s.scale_src. Возвращает (значение, описание, текст ошибки или None)"""
    scene = context.scene
    src = s.scale_src
    if src in ("VERTS", "VERTS_Z"):
        ob = context.active_object
        if ob is None or ob.type != "MESH":
            return None, "", "Выберите меш и два вершины в Edit Mode"
        if ob.mode == "EDIT":
            ob.update_from_editmode()
        sel = [v for v in ob.data.vertices if v.select]
        if len(sel) != 2:
            return None, "", "Нужно ровно 2 выделенных вершины, выделено %d" % len(sel)
        a, b = ob.matrix_world @ sel[0].co, ob.matrix_world @ sel[1].co
        if src == "VERTS_Z":
            return abs(a.z - b.z), "высота (по Z) между двумя выделенными вершинами '%s'" % ob.name, None
        return (a - b).length, "расстояние между двумя выделенными вершинами '%s'" % ob.name, None
    if src == "OBJS_Z":
        sel = list(context.selected_objects)
        if len(sel) != 2:
            return None, "", "Нужно выбрать ровно 2 объекта, выбрано %d" % len(sel)
        return abs(sel[0].matrix_world.translation.z - sel[1].matrix_world.translation.z), "высота (по Z) между началами координат '%s' и '%s'" % (sel[0].name, sel[1].name), None
    bodies = find_body(scene)
    if len(bodies) != 1:
        return None, "", "Нужен ровно один объект с role = body"
    if src == "BUF_SPAN":
        with at_rest_frame(scene):
            bufs = [world_bbox(o) for o in export_set(bodies[0]) if o.type == "MESH" and (role_of(o) or "").startswith("buffer_")]
        try:
            return buffer_span([(b[0][0] + b[1][0]) / 2.0 for b in bufs]), "расстояние между центрами буферов (%d) по ширине" % len(bufs), None
        except ValueError as e:
            return None, "", "%s: назначьте роли buffer_* буферам или возьмите «Две вершины»" % e
    if src == "BUF_WHEELS":
        with at_rest_frame(scene):
            bufs = [world_bbox(o) for o in export_set(bodies[0]) if o.type == "MESH" and (role_of(o) or "").startswith("buffer_")]
            whls = [world_bbox(o) for o in export_set(bodies[0]) if o.type == "MESH" and WHEEL_ROLE_RE.match(role_of(o) or "")]
        if not bufs:
            return None, "", "Нет мешей с ролью buffer_*: назначьте роли буферам или возьмите «Две вершины, по вертикали»"
        if not whls:
            return None, "", "Нет колёс wheel_<n>_<k> в модели (у вагонов колёса строит игра): возьмите «Две вершины, по вертикали» или «Два объекта, по вертикали»"
        val = buffer_rail_height([(b[0][2] + b[1][2]) / 2.0 for b in bufs], [w[0][2] for w in whls])
        return val, "высота центра буферов (%d) над низом колёс (%d)" % (len(bufs), len(whls)), None
    axis = {"BODY_X": 0, "BODY_Y": 1, "BODY_Z": 2}[src]
    with at_rest_frame(scene):
        boxes = [world_bbox(o) for o in export_set(bodies[0]) if o.type == "MESH"]
    if not boxes:
        return None, "", "В модели нет мешей"
    lo = min(b[0][axis] for b in boxes)
    hi = max(b[1][axis] for b in boxes)
    return hi - lo, "габарит модели по %s (в покое)" % "XYZ"[axis], None


def scale_target(s):
    """Известный размер в единицах игры: по шаблону или по введённому значению. Возвращает (единицы, описание)"""
    if s.scale_preset != "CUSTOM":
        label, value, unit = SCALE_PRESETS[s.scale_preset][:3]
        return scale_target_units(value, unit), label
    return scale_target_units(s.scale_value, "MM"), "%.4g мм модели" % s.scale_value


def scale_model(scene, f):
    """Масштабирует модель (кузов и все потомки) в f раз вокруг начала координат: меши, положения, пустышки, ключи положения (двери и подобное),
    параметры пантографа. Z=0 (ось буферов) остаётся на месте. EC_ref не трогается. Возвращает (число объектов, предупреждения)"""
    bodies = find_body(scene)
    if len(bodies) != 1:
        return 0, ["Нужен ровно один объект с role = body"]
    warns = []
    done = set()
    objs = list(export_set(bodies[0]))
    for o in objs:
        if o.type == "MESH" and o.data is not None and o.data.name not in done:
            done.add(o.data.name)
            if o.data.users > len([x for x in objs if x.data is o.data]):
                warns.append("Меш '%s' общий с объектами вне модели: они тоже масштабированы" % o.data.name)
            o.data.transform(Matrix.Scale(f, 4))
            o.data.update()
        o.location = o.location * f
        mpi = o.matrix_parent_inverse.copy()
        mpi.translation = mpi.translation * f
        o.matrix_parent_inverse = mpi
        if o.type == "EMPTY":
            o.empty_display_size *= f
        if len(o.modifiers):
            warns.append("У '%s' есть модификаторы: их размеры не масштабируются" % o.name)
        ad = o.animation_data
        if ad is not None and ad.action is not None:
            for fc in object_fcurves(o, ad.action):
                if fc.data_path == "location":
                    for kp in fc.keyframe_points:
                        kp.co[1] *= f
                        kp.handle_left[1] *= f
                        kp.handle_right[1] *= f
                    fc.update()
        if isinstance(o.get("ec_pan"), str):
            try:
                pj = json.loads(o["ec_pan"])
                for k in ("y0", "z0", "roof_z", "base_h", "L", "db", "hc"):   # длины пантографа; высота контакта над рельсом и buffer_h это числа игры, их масштаб не трогает
                    if k in pj:
                        pj[k] *= f
                o["ec_pan"] = json.dumps(pj)
            except ValueError:
                warns.append("Параметры ec_pan у '%s' не читаются" % o.name)
    return len(objs), warns


def mesh_datas(scene):
    """Меши модели без повторов по данным (общие данные обрабатываются один раз): [(объект, данные)]"""
    bodies = find_body(scene)
    if len(bodies) != 1:
        return []
    out, seen = [], set()
    for o in export_set(bodies[0]):
        if o.type == "MESH" and o.name not in (INS_MESH, LET_MESH) and o.data not in seen:   # меши надписей (I5, I6) без UV2: кисти они не нужны
            seen.add(o.data)
            out.append((o, o.data))
    return out


def uv_plan(n, rebuild_uv2=False):
    """Что делать с мешем, у которого n UV-карт: (создать UV1, создать UV2, заново развернуть имеющуюся UV2).
    Заново разворачивается вторая карта на месте (её данные перезаписываются, карта не удаляется): при сбое старая остаётся"""
    if n == 0:
        return True, True, False
    if n == 1:
        return False, True, False
    return False, False, bool(rebuild_uv2)


def remove_uv2(scene):
    """Убирает вторую UV-карту (UV2) у мешей модели; если карт меньше двух, мешу ничего не делает. Возвращает список имён мешей"""
    out = []
    seen = set()
    for o, me in mesh_datas(scene):
        if me.name in seen or len(me.uv_layers) < 2:
            continue
        seen.add(me.name)
        me.uv_layers.remove(me.uv_layers[1])
        me.uv_layers.active_index = 0
        out.append(o.name)
    return out


def add_uv2_weight(objs, value):
    """Записывает Custom Property uv2_weight (число, по умолчанию 1: множитель плотности UV2 при упаковке) всем переданным объектам.
    Возвращает, скольким записано"""
    value = max(UV2_WEIGHT_MIN, min(UV2_WEIGHT_MAX, float(value)))
    n = 0
    for o in objs:
        o["uv2_weight"] = value
        try:
            o.id_properties_ui("uv2_weight").update(min=UV2_WEIGHT_MIN, max=UV2_WEIGHT_MAX, soft_min=UV2_WEIGHT_MIN, soft_max=4.0,
                                                    description="Множитель линейной плотности UV2 при «UV2: общий атлас»")
        except Exception:
            pass   # границы в интерфейсе вторичны: старый Blender или нестандартный объект
        n += 1
    return n


def ensure_uvs(scene, rebuild_uv2=False):
    """Каждому мешу модели доводит число UV-карт до двух: UV1 (Smart UV Project, если карт нет) и UV2 для кисти (Smart UV Project
    с малым полем: острова это связные куски поверхности, а не отдельные грани, как у Lightmap Pack).
    Существующие карты не трогает (кроме UV2 при rebuild_uv2: она разворачивается заново на месте). Возвращает (список 'меш: что создано', список ошибок)"""
    view = bpy.context.view_layer
    prev_sel = [o for o in scene.objects if o.select_get()]
    prev_act = view.objects.active
    made, problems = [], []

    def unwrap(o, layer, how):
        for x in scene.objects:
            x.select_set(False)
        o.select_set(True)
        view.objects.active = o
        o.data.uv_layers.active = layer
        bpy.ops.object.mode_set(mode="EDIT")
        try:
            bpy.ops.mesh.select_all(action="SELECT")
            if how == "smart" or how == "smart2":
                # UV2 для кисти: поле малое, зазор между островами добирает расширение краски в игре (PaintBake), крупные острова не теряют тексели
                bpy.ops.uv.smart_project(**export_params(bpy.ops.uv.smart_project, angle_limit=math.radians(66.0),
                                                         island_margin=0.02 if how == "smart" else 0.004))
            else:
                # набор параметров lightmap_pack меняется между версиями Blender: передаём только существующие
                bpy.ops.uv.lightmap_pack(**export_params(bpy.ops.uv.lightmap_pack, PREF_CONTEXT="ALL_FACES", PREF_PACK_IN_ONE=True,
                                                         PREF_NEW_UVLAYER=False, PREF_APPLY_IMAGE=False, PREF_IMG_PX_SIZE=1024,
                                                         PREF_BOX_DIV=12, PREF_MARGIN_DIV=0.1))
        finally:
            bpy.ops.object.mode_set(mode="OBJECT")

    try:
        if view.objects.active is not None and view.objects.active.mode != "OBJECT":
            bpy.ops.object.mode_set(mode="OBJECT")
        seen = set()
        for o, me in mesh_datas(scene):
            n = len(me.uv_layers)
            new1, new2, redo = uv_plan(n, rebuild_uv2)
            if me.name in seen or not (new1 or new2 or redo):
                continue
            seen.add(me.name)
            did = []
            created = []
            try:
                if new1:
                    first = me.uv_layers.new(name="UV1")
                    created.append(first.name)
                    unwrap(o, first, "smart")
                    did.append("UV1")
                if new2:
                    second = me.uv_layers.new(name="UV2")
                    created.append(second.name)
                    unwrap(o, second, "smart2")
                    did.append("UV2")
                else:
                    unwrap(o, me.uv_layers[1], "smart2")
                    did.append("UV2 заново")
                me.uv_layers.active_index = 0
                me.uv_layers[0].active_render = True
                made.append("%s: %s" % (o.name, ", ".join(did)))
            except (RuntimeError, TypeError) as e:
                # откат: недоделанные карты не оставляем (пустая вторая карта хуже, чем её отсутствие)
                for nm in created:
                    lay = me.uv_layers.get(nm)
                    if lay is not None:
                        me.uv_layers.remove(lay)
                problems.append("%s: %s" % (o.name, e))
    finally:
        for x in scene.objects:
            x.select_set(False)
        for o in prev_sel:
            try:
                o.select_set(True)
            except RuntimeError:
                pass
        view.objects.active = prev_act
    return made, problems


UV2_WEIGHT_MIN = 0.05
UV2_WEIGHT_MAX = 8.0
UV2_FACES_FAST = 20000   # больше граней: упаковка по прямоугольникам (AABB), вогнутая слишком долгая


def decode_console(data):
    """Вывод дочернего процесса в текст: UTF-8, а если байты не UTF-8 (консоль Windows), то cp1251"""
    try:
        return data.decode("utf-8")
    except UnicodeDecodeError:
        return data.decode("cp1251", errors="replace")


def uv2_weight_of(obj):
    """Вес плотности UV2 меша: Custom Property uv2_weight на объекте (1 = как у всех). Это множитель линейной плотности текселей:
    2 даёт вдвое больше текселей на метр (нужные поверхности, например борта под надписи), 0.25 вчетверо меньше (колёса, шатуны, днище)"""
    try:
        w = float(obj.get("uv2_weight", 1.0))
    except (TypeError, ValueError):
        return 1.0
    return max(UV2_WEIGHT_MIN, min(UV2_WEIGHT_MAX, w))


def apply_uv2_weights(objs):
    """Масштабирует вторую UV-карту меша вокруг её центра на uv2_weight (после выравнивания плотности, до упаковки).
    Возвращает список 'меш: вес' для тех, у кого вес не 1"""
    done = []
    for o, me in objs:
        w = uv2_weight_of(o)
        if abs(w - 1.0) < 1e-6 or len(me.uv_layers) < 2:
            continue
        data = me.uv_layers[1].data
        n = len(data)
        if n == 0:
            continue
        cx = sum(d.uv.x for d in data) / n
        cy = sum(d.uv.y for d in data) / n
        for d in data:
            u = d.uv
            d.uv = (cx + (u.x - cx) * w, cy + (u.y - cy) * w)
        done.append("%s: %.2f" % (o.name, w))
    return done


def uv2_stats(scene):
    """По мешам со второй UV-картой: [(имя, граней, площадь поверхности м2 (с масштабом объекта), площадь UV2 в долях листа)]"""
    rows = []
    for o, me in mesh_datas(scene):
        if len(me.uv_layers) < 2:
            continue
        data = me.uv_layers[1].data
        sc = o.matrix_world.to_scale()
        k = abs(sc.x * sc.y * sc.z) ** (2.0 / 3.0) or 1.0
        a3 = 0.0
        au = 0.0
        for p in me.polygons:
            a3 += p.area
            ls, cnt = p.loop_start, p.loop_total
            u0 = data[ls].uv
            for i in range(1, cnt - 1):
                u1 = data[ls + i].uv
                u2 = data[ls + i + 1].uv
                au += abs((u1.x - u0.x) * (u2.y - u0.y) - (u2.x - u0.x) * (u1.y - u0.y)) * 0.5
        rows.append((o.name, len(me.polygons), a3 * k, au))
    return rows


def format_uv2_stats(rows, resolutions=(1024, 2048)):
    """Текст отчёта UV2: итог по общему листу и таблица по мешам (самые большие по поверхности)"""
    if not rows:
        return "Нет мешей со второй UV-картой (кнопка «Создать UV1/UV2»)."
    tot3 = sum(r[2] for r in rows)
    totu = sum(r[3] for r in rows)
    lines = ["UV2 общего листа: мешей %d, граней %d, поверхность %.1f м2, занято %.1f%% листа." % (len(rows), sum(r[1] for r in rows), tot3, 100.0 * totu)]
    if totu > 0:
        lines.append("Тексель: " + "; ".join("при слое %d около %.1f см" % (res, 100.0 * math.sqrt(tot3 / (totu * res * res))) for res in resolutions) + ".")
        if totu < 0.25:
            lines.append("Заполнение мало: острова крошечные или поле упаковки велико для их числа. Уменьшите поле (пиксели в панели), уберите из атласа мелкие "
                         "детали (Custom Property uv2_weight 0.25 у колёс, шатунов, днища) и упакуйте заново.")
    lines.append("")
    lines.append("Меш: граней, поверхность м2, доля листа %%, тексель см (слой %d)" % resolutions[0])
    for name, faces, a3, au in sorted(rows, key=lambda r: -r[2])[:14]:
        tex = 100.0 * math.sqrt(a3 / (au * resolutions[0] ** 2)) if au > 0 else 0.0
        lines.append("  %s: %d, %.2f, %.2f%%, %.1f" % (name, faces, a3, 100.0 * au, tex))
    if len(rows) > 14:
        lines.append("  ... и ещё %d" % (len(rows) - 14))
    return "\n".join(lines)


def pack_shared_uv2(scene, margin_px=1.0, res=1024):
    """UV2 всех мешей модели в один общий лист: острова всех мешей получают одну плотность (Average Islands Scale), затем плотность
    меша умножается на его uv2_weight, и всё упаковывается вместе без перекрытий. Поле между островами задаётся в пикселях листа
    (margin_px при разрешении res): оно делится на res и передаётся долей листа. Зазор в игре достраивает расширение краски (PaintBake).
    Нужна для кисти Library: один слой краски на всю модель. Работает со второй UV-картой (UV2) каждого меша;
    у кого её нет, сначала «Создать UV1/UV2». Возвращает (сколько мешей упаковано, список проблем, список весов)"""
    view = bpy.context.view_layer
    tool = scene.tool_settings
    pairs = mesh_datas(scene)
    problems = []
    objs = []
    for o, me in pairs:
        if len(me.uv_layers) < 2:
            problems.append("%s: нет второй UV-карты (сначала «Создать UV1/UV2»)" % o.name)
        else:
            objs.append((o, me))
    if problems or not objs:
        return 0, problems or ["в модели нет мешей"], []
    margin = max(0.0, margin_px) / float(max(res, 1))
    faces = sum(len(me.polygons) for _o, me in objs)
    weights = []
    prev_sel = [o for o in scene.objects if o.select_get()]
    prev_act = view.objects.active
    prev_sync = tool.use_uv_select_sync
    prev_active_uv = {me.name: me.uv_layers.active_index for _o, me in objs}
    try:
        if prev_act is not None and prev_act.mode != "OBJECT":
            bpy.ops.object.mode_set(mode="OBJECT")
        for x in scene.objects:
            x.select_set(False)
        for o, me in objs:
            o.select_set(True)
            me.uv_layers.active_index = 1     # правим вторую карту
        view.objects.active = objs[0][0]
        tool.use_uv_select_sync = True        # выбор UV следует за выбором граней: все UV выбраны без окна UV-редактора

        def edit_all(op):
            bpy.ops.object.mode_set(mode="EDIT")  # правка сразу всех выбранных мешей (Multi-Object Editing)
            try:
                bpy.ops.mesh.select_all(action="SELECT")
                op()
            finally:
                bpy.ops.object.mode_set(mode="OBJECT")

        edit_all(lambda: bpy.ops.uv.average_islands_scale())
        weights = apply_uv2_weights(objs)     # данные UV доступны в режиме объекта, после выхода из правки они записаны
        pack_kw = dict(rotate=True, scale=True, margin_method="FRACTION", margin=margin)
        if faces > UV2_FACES_FAST:
            pack_kw["shape_method"] = "AABB"
        edit_all(lambda: bpy.ops.uv.pack_islands(**export_params(bpy.ops.uv.pack_islands, **pack_kw)))
    except (RuntimeError, TypeError) as e:
        problems.append(str(e))
    finally:
        tool.use_uv_select_sync = prev_sync
        for _o, me in objs:
            me.uv_layers.active_index = prev_active_uv.get(me.name, 0)
        for x in scene.objects:
            x.select_set(False)
        for o in prev_sel:
            try:
                o.select_set(True)
            except RuntimeError:
                pass
        view.objects.active = prev_act
    return (0 if problems else len(objs)), problems, weights


def trim_uvs(scene, keep=2):
    """Оставляет у мешей модели первые keep UV-карт. Возвращает список 'меш: сколько убрано'"""
    out = []
    for o, me in mesh_datas(scene):
        n = len(me.uv_layers)
        if n <= keep:
            continue
        while len(me.uv_layers) > keep:
            me.uv_layers.remove(me.uv_layers[len(me.uv_layers) - 1])
        me.uv_layers.active_index = 0
        out.append("%s: убрано %d" % (o.name, n - keep))
    return out


def rotation_path(obj):
    return {"QUATERNION": "rotation_quaternion", "AXIS_ANGLE": "rotation_axis_angle"}.get(obj.rotation_mode, "rotation_euler")


def set_linear(act):
    """Linear всем ключам действия; возвращает, сколько ключей изменено"""
    n = 0
    for fc in iter_fcurves(act):
        for kp in fc.keyframe_points:
            if kp.interpolation != "LINEAR":
                kp.interpolation = "LINEAR"
                n += 1
        try:
            fc.update()
        except Exception:
            pass
    return n


def linear_stats(act):
    """(каналов, ключей, ключей не Linear) в действии"""
    fcs = keys = bad = 0
    for fc in iter_fcurves(act):
        fcs += 1
        for kp in fc.keyframe_points:
            keys += 1
            if kp.interpolation != "LINEAR":
                bad += 1
    return fcs, keys, bad


def remove_static_channels(act, eps=1e-4):
    """Удаляет из действия каналы, у которых все ключи равны (ключи покоя без движения): в .glb остаётся только то, что двигается.
    Возвращает число удалённых каналов"""
    removed = 0
    for coll in fcurve_collections(act):
        static = []
        for fc in coll:
            vals = [kp.co[1] for kp in fc.keyframe_points]
            if vals and (max(vals) - min(vals)) <= eps:
                static.append(fc)
        for fc in static:
            try:
                coll.remove(fc)
                removed += 1
            except (RuntimeError, ReferenceError, TypeError, ValueError):
                pass
    return removed


def object_mech_id(obj):
    """Id механизма объекта: из имени его действия mech_<id>, иначе из Custom Property mech_id (её пишет «Ключ: покой»). None, если нет"""
    if obj is None:
        return None
    for act in object_actions(obj):
        if act.name.startswith("mech_"):
            return act.name[5:]
    v = obj.get("mech_id")
    return v if isinstance(v, str) and v else None


def mech_id_taken(scene, obj, mech_id):
    """Имя объекта, у которого уже есть действие mech_<mech_id> (кроме obj), иначе None: Blender дописал бы к имени .001"""
    name = "mech_" + mech_id
    for o in scene.objects:
        if o is not obj and any(a.name == name for a in object_actions(o)):
            return o.name
    return None


def mech_key(scene, obj, mech_id, frame, rest):
    obj.keyframe_insert(data_path="location", frame=frame)
    obj.keyframe_insert(data_path=rotation_path(obj), frame=frame)
    act = obj.animation_data.action if obj.animation_data else None
    if act is None:
        return None
    if rest:
        want = "mech_" + mech_id
        old = bpy.data.actions.get(want)
        if old is not None and old is not act and old.users == 0:
            bpy.data.actions.remove(old)   # осиротевшее действие прежнего объекта: иначе Blender назвал бы это mech_<id>.001
        act.name = want
        obj["mech_id"] = mech_id  # видно во вкладке Object, Custom Properties; уйдёт в extras узла
    else:
        remove_static_channels(act)  # после ключа рабочего положения лишние каналы без движения не нужны
    set_linear(act)
    return act


# Id механизма в панели следует за активным объектом (msgbus: смена активного объекта)
_MSGBUS_OWNER = object()


def _on_active_changed():
    try:
        mid = object_mech_id(bpy.context.view_layer.objects.active)
        if mid:
            bpy.context.scene.ec_tools.mech_id = mid
    except Exception:
        pass


def subscribe_active_object():
    try:
        bpy.msgbus.clear_by_owner(_MSGBUS_OWNER)
        bpy.msgbus.subscribe_rna(key=(bpy.types.LayerObjects, "active"), owner=_MSGBUS_OWNER, args=(), notify=_on_active_changed)
    except Exception:
        pass


@bpy.app.handlers.persistent
def _load_post(_dummy=None):
    subscribe_active_object()


def export_params(op, **wanted):
    """Оставляет только те параметры, которые есть у оператора в этой версии Blender"""
    return export_params_split(op, **wanted)[0]


def export_params_split(op, **wanted):
    """(параметры, которые есть у оператора в этой версии Blender; имена пропущенных). Пропущенные сообщает отчёт экспорта:
    переименованный в новой версии параметр иначе молча вернулся бы к значению по умолчанию"""
    names = {p.identifier for p in op.get_rna_type().properties}
    return {k: v for k, v in wanted.items() if k in names}, sorted(k for k in wanted if k not in names)


def do_export(scene, filepath, kind="trains", buffer_h=BUFFER_H, brush=False, run_preflight=True):
    """Экспорт кузова с потомками. Возвращает (ok, сообщение, отчёт: проверка модели и проверка готового файла)"""
    items = check_model(scene, buffer_h, kind, brush)
    if any(lv == "ERROR" for lv, _, _ in items):
        return False, "Экспорт остановлен: в проверке есть ERROR.", format_report(items)
    body = find_body(scene)[0]
    view = bpy.context.view_layer
    prev_sel = [o for o in scene.objects if o.select_get()]
    prev_act = view.objects.active
    for o in scene.objects:
        o.select_set(False)
    for o in export_set(body):
        try:
            o.select_set(True)
        except RuntimeError:
            pass
    view.objects.active = body
    os.makedirs(os.path.dirname(filepath) or ".", exist_ok=True)
    kw, dropped = export_params_split(
        bpy.ops.export_scene.gltf,
        filepath=filepath, export_format="GLB", use_selection=True, export_apply=True, export_extras=True,
        export_cameras=False, export_lights=False, export_yup=True, export_animations=True,
        export_animation_mode="ACTIONS", export_force_sampling=False, export_skins=False, export_morph=False,
        export_draco_mesh_compression_enable=False, export_texcoords=True, export_normals=True, export_materials="EXPORT",
        export_image_format="AUTO", export_attributes=False,
    )
    if dropped:
        items.append(("INFO", "Параметры экспорта glTF, которых нет в этой версии Blender (пропущены, действуют значения по умолчанию): %s." % ", ".join(dropped), None))
    try:
        with at_rest_frame(scene):   # узлы .glb получают позу текущего кадра: экспорт идёт на кадре покоя
            bpy.ops.export_scene.gltf(**kw)
    finally:
        for o in scene.objects:
            o.select_set(False)
        for o in prev_sel:
            try:
                o.select_set(True)
            except RuntimeError:
                pass
        view.objects.active = prev_act
    report = ""
    for lv, msg in patch_glb_import(filepath):
        items.append((lv, msg, None))
    pre = run_preflight_tool(filepath, kind, brush) if run_preflight else ""
    report = format_report(items)
    if pre:
        report += "\n\n=== Проверка готового файла (glb_preflight) ===\n" + pre
    return True, "Экспортировано: %s" % filepath, report


def preflight_path():
    cand = []
    try:
        cand.append(Path(__file__).resolve().parent.parent / "glb_preflight.py")
    except NameError:
        pass
    root = repo_root()
    if root:
        cand.append(root / "tools" / "glb_preflight.py")
    for c in cand:
        if c.exists():
            return c
    return None


def run_preflight_tool(glb, kind, brush):
    pf = preflight_path()
    if pf is None:
        return "tools/glb_preflight.py не найден: запустите проверку файла вручную."
    cmd = [sys.executable, str(pf), glb, "--kind", "building" if kind == "buildings" else "wagon"]
    if brush:
        cmd.append("--brush")
    proc = None
    try:
        # Байты через канал и своя расшифровка: в Blender 5 на Windows subprocess.run(capture_output, text) вернул stdout None
        flags = getattr(subprocess, "CREATE_NO_WINDOW", 0)   # Windows: без мигающего окна консоли
        # Python на Windows при выводе в канал берёт кодировку консоли (cp1251): просим UTF-8 явно, иначе в отчёте кракозябры
        env = dict(os.environ, PYTHONIOENCODING="utf-8", PYTHONUTF8="1")
        proc = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, creationflags=flags, env=env)
        out, _ = proc.communicate(timeout=120)
        text = decode_console(out or b"")
        if not text.strip():
            return "glb_preflight.py ничего не вывел (код %s): запустите проверку файла вручную." % proc.returncode
        return text
    except subprocess.TimeoutExpired:
        if proc is not None:
            proc.kill()
        return "glb_preflight.py не уложился в 120 секунд: запустите проверку файла вручную."
    except (OSError, subprocess.SubprocessError) as e:
        return "Не удалось запустить glb_preflight.py: %s" % e


def models_dir_of(s):
    """Папка моделей игры: из настройки панели, иначе data/models найденного репозитория, иначе рядом с .blend"""
    md = getattr(s, "models_dir", "")
    if md:
        return Path(bpy.path.abspath(md))
    root = repo_root()
    if root:
        return root / "data" / "models"
    return Path(os.path.dirname(bpy.data.filepath) if bpy.data.filepath else os.getcwd())


def model_id_of(s):
    """Id модели: имя файла .blend (в командной строке --id). Отдельного поля в панели нет"""
    mid = (getattr(s, "model_id", "") or "").strip()
    if mid:
        return mid
    return Path(bpy.data.filepath).stem if bpy.data.filepath else "model"


def default_export_path(s):
    mid = model_id_of(s)
    return str(models_dir_of(s) / mid / (mid + ".glb"))


# ---------------------------------------------------------------- Надписи: Text в атлас и квадраты (ATTN_22 I5)

INS_MESH = "Inscriptions"                # один меш со всеми квадратами надписей, ребёнок кузова
INS_MATERIAL = "trim_inscriptions"       # не paint_*: надпись не перекрашивается (решение автора, I5); alphaMode MASK
INS_SRC_COLLECTION = "EC_text_src"       # исходные Text после запекания: не потомки кузова, в экспорт не идут
INS_ATLAS_SUFFIX = "_inscriptions.png"   # атлас кладётся рядом с .glb: <id>_inscriptions.png
INS_ATLAS_MAX = 2048
INS_GUTTER = 8                           # px вокруг надписи в атласе: цвет продлён, альфа 0 (мипы не тянут чужой цвет и тёмную кайму)
INS_PAD = 1                              # px вокруг букв внутри рендера (край сглаживания не обрезается)
INS_HIT_MAX = 0.10                       # м: луч, попавший дальше 10 см от плоскости надписи, считается чужой геометрией
INS_OFFSET_MIN_MM = 1.0                  # меньше: предупреждение о z-fighting


def next_pow2(n):
    p = 1
    while p < n:
        p *= 2
    return p


def quad_px(size_m, mm_px):
    """Размер надписи в пикселях рендера по габариту (м) и чёткости (мм на пиксель), с полем INS_PAD с каждой стороны"""
    return max(4, int(math.ceil(size_m * 1000.0 / mm_px - 1e-9))) + 2 * INS_PAD


def _shelf(sizes, order, side):
    x = y = shelf_h = 0
    pos = [None] * len(sizes)
    for i in order:
        w, h = sizes[i]
        if x + w > side:
            x, y, shelf_h = 0, y + shelf_h, 0
        pos[i] = (x, y)
        x += w
        shelf_h = max(shelf_h, h)
    return pos, y + shelf_h


def pack_rects(sizes, max_side=INS_ATLAS_MAX):
    """Укладка прямоугольников (w, h) полками в атлас со сторонами степени двойки, наименьшей площади.
    Возвращает ([(x, y)], W, H) или None, если не влезает в max_side"""
    if not sizes:
        return [], 0, 0
    widest = max(w for w, _ in sizes)
    if widest > max_side:
        return None
    order = sorted(range(len(sizes)), key=lambda i: (-sizes[i][1], -sizes[i][0], i))
    best = None
    side = max(16, next_pow2(widest))
    while side <= max_side:
        pos, used_h = _shelf(sizes, order, side)
        if used_h <= max_side:
            w_used = max(p[0] + sizes[i][0] for i, p in enumerate(pos))
            cand = (pos, next_pow2(w_used), next_pow2(used_h))
            if best is None or cand[1] * cand[2] < best[1] * best[2]:
                best = cand
        side *= 2
    return best


def uv_rect(x, y, w, h, atlas_w, atlas_h, gutter=INS_GUTTER):
    """UV внутренней части ячейки (без поля): (u0, v0, u1, v1), v от низа листа, как у картинок Blender"""
    return ((x + gutter) / atlas_w, (y + gutter) / atlas_h, (x + gutter + w) / atlas_w, (y + gutter + h) / atlas_h)


def linear_to_srgb(c):
    c = max(0.0, min(1.0, float(c)))
    return c * 12.92 if c <= 0.0031308 else 1.055 * (c ** (1.0 / 2.4)) - 0.055


def compose_atlas(items, positions, atlas_w, atlas_h, gutter=INS_GUTTER):
    """items: [{'alpha': ndarray (h, w) 0..1, строка 0 внизу (как у картинок Blender), 'color': (r, g, b) sRGB 0..1,
    необязательно 'rgb': ndarray (h, w, 3) 0..1 цвет по пикселям (табличка)}].
    Возвращает ndarray (H, W, 4) uint8, строка 0 внизу. Цвет надписи продлён на всё поле ячейки (мипы без тёмной каймы),
    альфа только в буквах; вне ячеек всё 0"""
    import numpy as np
    out = np.zeros((atlas_h, atlas_w, 4), dtype=np.uint8)
    for it, (x, y) in zip(items, positions):
        a = it["alpha"]
        h, w = a.shape
        rgb = np.array([int(round(max(0.0, min(1.0, c)) * 255.0)) for c in it["color"]], dtype=np.uint8)
        out[y:y + h + 2 * gutter, x:x + w + 2 * gutter, 0:3] = rgb
        if "rgb" in it:      # табличка: цвет по пикселям (фон, рамка, текст), поле ячейки остаётся цветом рамки (color)
            out[y + gutter:y + gutter + h, x + gutter:x + gutter + w, 0:3] = np.clip(np.rint(it["rgb"] * 255.0), 0, 255).astype(np.uint8)
        out[y + gutter:y + gutter + h, x + gutter:x + gutter + w, 3] = np.clip(np.rint(a * 255.0), 0, 255).astype(np.uint8)
    return out


# Табличка (ATTN_22 I8c): те же параметры и границы, что у записи надписи в игре (InscriptionData.sanitize_plate). Лежат на объекте Text
# как Custom Properties: plate (1), plate_bg, plate_frame (цвета "#rrggbb" sRGB), plate_frame_mm, plate_pad_cm, plate_radius_cm.
# Цвет текста берётся из материала Text, как у обычной надписи
PLATE_FRAME_MM_MAX = 50.0
PLATE_PAD_CM_MAX = 50.0
PLATE_RADIUS_CM_MAX = 30.0
PLATE_DEFAULTS = {"bg": (1.0, 1.0, 1.0), "frame": (0.0, 0.0, 0.0), "frame_mm": 10.0, "pad_cm": 3.0, "radius_cm": 2.0}   # как в игре: рамка 1 см, поля 3 см, радиус 2 см
PLATE_PROP_KEYS = ("plate", "plate_bg", "plate_frame", "plate_frame_mm", "plate_pad_cm", "plate_radius_cm")


def rgb_hex(c):
    """(r, g, b) sRGB 0..1 в "#rrggbb"""
    return "#%02x%02x%02x" % tuple(int(round(max(0.0, min(1.0, float(v))) * 255.0)) for v in c[:3])


def parse_color(v, default):
    """Цвет sRGB (r, g, b) 0..1 из "#rrggbb" или последовательности 3-4 чисел; иначе default"""
    if isinstance(v, str):
        t = v.strip().lstrip("#")
        if len(t) in (6, 8) and all(ch in "0123456789abcdefABCDEF" for ch in t):
            return tuple(int(t[i:i + 2], 16) / 255.0 for i in (0, 2, 4))
        return default
    try:
        seq = [float(x) for x in v]
    except (TypeError, ValueError):
        return default
    if len(seq) in (3, 4):
        return tuple(max(0.0, min(1.0, x)) for x in seq[:3])
    return default


def _plate_num(v, default, hi):
    try:
        x = float(v)
    except (TypeError, ValueError):
        return default
    return max(0.0, min(hi, x)) if x == x else default


def sanitize_plate(raw):
    """Проверенная табличка {bg, frame (r, g, b), frame_mm, pad_cm, radius_cm} или None (raw не словарь). bg None: без фона (только рамка);
    это явный пустой bg ("", "none", "transparent"), а отсутствие bg даёт белый фон"""
    if not isinstance(raw, dict):
        return None
    d = PLATE_DEFAULTS
    no_fill = "bg" in raw and isinstance(raw["bg"], str) and raw["bg"].strip().lower() in ("", "none", "transparent")
    return {"bg": None if no_fill else parse_color(raw.get("bg"), d["bg"]), "frame": parse_color(raw.get("frame"), d["frame"]),
            "frame_mm": _plate_num(raw.get("frame_mm"), d["frame_mm"], PLATE_FRAME_MM_MAX),
            "pad_cm": _plate_num(raw.get("pad_cm"), d["pad_cm"], PLATE_PAD_CM_MAX),
            "radius_cm": _plate_num(raw.get("radius_cm"), d["radius_cm"], PLATE_RADIUS_CM_MAX)}


def plate_from_props(props):
    """Табличка из Custom Properties объекта (props: словарь или объект с .get) или None, если plate не включён"""
    if not props.get("plate"):
        return None
    raw = {"frame": props.get("plate_frame"), "frame_mm": props.get("plate_frame_mm"), "pad_cm": props.get("plate_pad_cm"), "radius_cm": props.get("plate_radius_cm")}
    bg = props.get("plate_bg")
    if bg is not None:        # нет ключа: белый фон; пустая строка: без фона
        raw["bg"] = bg
    return sanitize_plate(raw)


def plate_props(plate):
    """Custom Properties для записи таблички на объект Text (обратное к plate_from_props)"""
    return {"plate": 1, "plate_bg": "" if plate["bg"] is None else rgb_hex(plate["bg"]), "plate_frame": rgb_hex(plate["frame"]), "plate_frame_mm": float(plate["frame_mm"]),
            "plate_pad_cm": float(plate["pad_cm"]), "plate_radius_cm": float(plate["radius_cm"])}


def ink_bounds(alpha, threshold=0.02):
    """(x0, y0, x1, y1) прямоугольник, где альфа выше порога (x1, y1 не включая); None, если пусто. Строка 0 внизу, как у картинок Blender"""
    import numpy as np
    ys, xs = np.nonzero(alpha > threshold)
    if len(xs) == 0:
        return None
    return int(xs.min()), int(ys.min()), int(xs.max()) + 1, int(ys.max()) + 1


def compose_plate(alpha, text_rgb, plate, mm_px):
    """Табличка из альфы текста: плашка со скруглением и рамкой (расстояние до края, сглаживание по пикселю), текст цветом text_rgb поверх.
    alpha: ndarray (h, w) 0..1, строка 0 внизу; plate: sanitize_plate (bg None: без фона, только рамка). Поля считаются от самих букв
    (границы чернил), поэтому сверху, снизу и по бокам одинаковы, как у таблички в игре. Размер = буквы плюс рамка и поля с каждой стороны
    (пиксели по mm_px). Возвращает {'rgb': (H, W, 3) 0..1, 'alpha': (H, W), 'w', 'h', 'dx', 'dy'}: dx, dy смещение центра букв от центра
    кадра alpha в пикселях (x вправо, y вверх): на столько сдвигается центр квадрата. Цвет под альфой 0 сохранён (внутри без фона цвет
    текста, снаружи цвет рамки), поле ячейки атласа даёт compose_atlas. None, если букв нет"""
    import numpy as np
    box = ink_bounds(alpha)
    if box is None:
        return None
    x0, y0, x1, y1 = box
    ink = alpha[y0:y1, x0:x1]
    th, tw = ink.shape
    frame_px = int(round(plate["frame_mm"] / mm_px))
    if plate["frame_mm"] > 0.0:
        frame_px = max(frame_px, 1)
    m = frame_px + int(round(plate["pad_cm"] * 10.0 / mm_px))
    w, h = tw + 2 * m, th + 2 * m
    r = min(int(round(plate["radius_cm"] * 10.0 / mm_px)), min(w, h) // 2)
    yy, xx = np.mgrid[0:h, 0:w]
    px = xx + 0.5 - w / 2.0
    py = yy + 0.5 - h / 2.0
    qx = np.abs(px) - (w / 2.0 - r)
    qy = np.abs(py) - (h / 2.0 - r)
    d = np.hypot(np.maximum(qx, 0.0), np.maximum(qy, 0.0)) + np.minimum(np.maximum(qx, qy), 0.0) - r
    a_out = np.clip(0.5 - d, 0.0, 1.0)
    a_in = np.clip(0.5 - (d + frame_px), 0.0, 1.0)
    fr = np.array(plate["frame"], dtype=np.float64)
    tcol = np.array(text_rgb, dtype=np.float64)
    fill = plate["bg"] is not None
    bgc = np.array(plate["bg"] if fill else text_rgb, dtype=np.float64)
    ring = a_out - a_in                                   # доля рамки в пикселе
    inner = a_in if fill else np.zeros_like(a_in)         # доля фона (без фона 0)
    base_a = ring + inner
    base_rgb = (fr * ring[..., None] + bgc * inner[..., None]) / np.maximum(base_a, 1e-6)[..., None]
    ta = np.zeros((h, w), dtype=np.float64)
    ta[m:m + th, m:m + tw] = ink
    out_a = ta + base_a * (1.0 - ta)
    out_rgb = (tcol * ta[..., None] + base_rgb * (base_a * (1.0 - ta))[..., None]) / np.maximum(out_a, 1e-6)[..., None]
    empty = out_a < 1e-4
    inside = (a_in > 0.5)[..., None]
    out_rgb = np.where(empty[..., None], np.where(inside, tcol, fr), out_rgb)
    return {"rgb": out_rgb, "alpha": out_a, "w": w, "h": h, "dx": (x0 + x1) / 2.0 - alpha.shape[1] / 2.0, "dy": (y0 + y1) / 2.0 - alpha.shape[0] / 2.0}


# Встроенные картинки .glb и импорт Godot: режим «Extract Textures» (gltf/embedded_image_handling = 1, по умолчанию) выносит картинку в файл
# <имя glb>_<имя картинки>.png один раз и при новом экспорте не обновляет; режим 3 (Embed as Uncompressed) берёт её из .glb каждый раз
GLB_EMBED_KEY = "gltf/embedded_image_handling"
GLB_EMBED_OK = 3


def glb_embedded_image_names(path):
    """Имена картинок, встроенных в .glb (bufferView), по JSON-части файла; [] если файла нет или формат другой"""
    import json
    try:
        with open(path, "rb") as f:
            head = f.read(20)
            if len(head) < 20 or head[:4] != b"glTF":
                return []
            n = struct.unpack("<I", head[12:16])[0]
            doc = json.loads(f.read(n).decode("utf-8"))
    except (OSError, ValueError, struct.error):
        return []
    return [im.get("name", "") for im in doc.get("images", []) if "bufferView" in im]


def patch_import_text(text, value=GLB_EMBED_OK):
    """Текст .glb.import с gltf/embedded_image_handling = value, если сейчас 0 или 1 (отбросить или вынести в файлы). (новый текст, прежнее значение);
    значение None и текст без изменений, если ключа нет или режим уже 2 или 3 (выбор автора не трогаем)"""
    out, old = [], None
    for line in text.split("\n"):
        if line.strip().startswith(GLB_EMBED_KEY + "="):
            try:
                cur = int(line.split("=", 1)[1].strip())
            except ValueError:
                cur = None
            if cur in (0, 1):
                old = cur
                line = "%s=%d%s" % (GLB_EMBED_KEY, value, "\r" if line.endswith("\r") else "")     # перевод строки файла сохраняем
        out.append(line)
    return "\n".join(out), old


def patch_glb_import(glb_path):
    """После экспорта: у модели со встроенными картинками (атлас надписей) переставляет импорт Godot на «Embed as Uncompressed», чтобы картинка
    всегда брались из .glb. Возвращает строки для отчёта (пусто, если ничего не нужно). Устаревшие вынесенные файлы не удаляет, а перечисляет"""
    names = glb_embedded_image_names(glb_path)
    if not names:
        return []
    msgs = []
    imp = glb_path + ".import"
    if os.path.exists(imp):
        try:
            with open(imp, encoding="utf-8", newline="") as f:
                text = f.read()
            new, old = patch_import_text(text)
            if old is not None:
                with open(imp, "w", encoding="utf-8", newline="") as f:
                    f.write(new)
                msgs.append(("INFO", "Импорт Godot (%s): Embedded Image Handling %d переставлен на 3 (Embed as Uncompressed): встроенная картинка надписей всегда берётся из .glb, "
                                     "Godot перечитает модель при фокусе." % (os.path.basename(imp), old)))
        except OSError as e:
            msgs.append(("WARN", "Не удалось поправить %s (%s): поставьте в Import Godot Embedded Image Handling = Embed as Uncompressed вручную." % (os.path.basename(imp), e)))
    stem = os.path.splitext(os.path.basename(glb_path))[0]
    folder = os.path.dirname(os.path.abspath(glb_path))
    stale = sorted({c for n in names if n for c in ("%s_%s.png" % (stem, n), "%s_%s.png" % (stem, os.path.splitext(n)[0])) if os.path.exists(os.path.join(folder, c))})
    if stale:
        msgs.append(("WARN", "Рядом лежат картинки, вынесенные Godot из .glb при прежнем импорте (устарели, не обновлялись): %s. Удалите их вместе с .import." % ", ".join(stale)))
    return msgs


def png_bytes(rgba):
    """PNG RGBA 8 бит из ndarray (H, W, 4) uint8, строка 0 внизу (картинка переворачивается: в файле строка 0 вверху). Без Blender и PIL"""
    h, w = rgba.shape[0], rgba.shape[1]
    raw = b"".join(b"\x00" + rgba[r].tobytes() for r in range(h - 1, -1, -1))

    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b""))


def atlas_memory_kb(w, h):
    """Память атласа RGBA8 с мипами, КБ"""
    return w * h * 4 * 4.0 / 3.0 / 1024.0


def inscription_atlas_path(s):
    """Атлас рядом с .glb: <папка модели>/<id>_inscriptions.png"""
    return str(Path(default_export_path(s)).with_name(model_id_of(s) + INS_ATLAS_SUFFIX))


def text_color(obj):
    """Цвет надписи (sRGB 0..1): Base Color или Emission материала Text (первый слот с цветом), иначе цвет объекта (Object, Viewport Display).
    Цвета Blender линейные: переводятся в sRGB для PNG"""
    lin = None
    for sl in obj.material_slots:
        mat = sl.material
        if mat is None:
            continue
        nt = getattr(mat, "node_tree", None)
        if nt is not None:
            for n in nt.nodes:
                sock = n.inputs.get("Base Color") if n.type == "BSDF_PRINCIPLED" else (n.inputs.get("Color") if n.type == "EMISSION" else None)
                if sock is not None and not sock.is_linked:
                    lin = tuple(sock.default_value)[:3]
                    break
        if lin is None:
            lin = tuple(mat.diffuse_color)[:3]
        break
    if lin is None:
        lin = tuple(obj.color)[:3]
    return tuple(linear_to_srgb(c) for c in lin)


def text_bounds(obj):
    """Габарит Text в его плоскости (локальные оси, до масштаба): (x0, x1, y0, y1)"""
    ev = obj.evaluated_get(depsgraph())
    xs = [c[0] for c in ev.bound_box]
    ys = [c[1] for c in ev.bound_box]
    return min(xs), max(xs), min(ys), max(ys)


def _set_attrs(obj, **kw):
    """Выставляет свойства, которых может не быть в этой версии Blender"""
    for k, v in kw.items():
        try:
            setattr(obj, k, v)
        except (AttributeError, TypeError, ValueError):
            pass


def render_text_alpha(obj, mm_px):
    """Рендерит Text сверху (ортографическая камера вдоль его локальной -Z, Workbench, плоский свет, прозрачный фон) и возвращает
    {'alpha': ndarray (h, w) 0..1 строка 0 внизу, 'center': Vector, 'u': Vector, 'v': Vector, 'n': Vector (оси надписи в мире),
    'w_m', 'h_m': размер кадра в метрах} или None, если надпись пустая. ValueError: не влезает в атлас на этой чёткости"""
    import numpy as np
    world = obj.matrix_world.copy()
    loc, rot, scl = world.decompose()
    sx, sy = abs(scl.x), abs(scl.y)
    x0, x1, y0, y1 = text_bounds(obj)
    w_m, h_m = (x1 - x0) * sx, (y1 - y0) * sy
    if w_m < 1e-4 or h_m < 1e-4:
        return None
    wpx, hpx = quad_px(w_m, mm_px), quad_px(h_m, mm_px)
    limit = INS_ATLAS_MAX - 2 * INS_GUTTER
    if wpx > limit or hpx > limit:
        raise ValueError("Text '%s': %.2f x %.2f м при %.1f мм/px дают %d x %d px, больше предела %d. Увеличьте «мм на пиксель»." %
                         (obj.name, w_m, h_m, mm_px, wpx, hpx, limit))
    frame_w, frame_h = wpx * mm_px / 1000.0, hpx * mm_px / 1000.0
    local_c = Vector(((x0 + x1) / 2.0 * sx, (y0 + y1) / 2.0 * sy, 0.0))
    center = loc + rot @ local_c

    scn = bpy.data.scenes.new("EC_text_tmp")
    cam_data = bpy.data.cameras.new("EC_text_cam")
    cam_data.type = "ORTHO"
    cam_data.ortho_scale = max(frame_w, frame_h)
    cam_data.clip_start = 0.01
    cam_data.clip_end = 10.0
    cam = bpy.data.objects.new("EC_text_cam", cam_data)
    tmp = obj.copy()          # общие данные Text; удаляется ниже вместе с временной сценой
    tmpdir = tempfile.mkdtemp(prefix="ec_text_")
    png = os.path.join(tmpdir, "t.png")
    img = None
    try:
        scn.collection.objects.link(cam)
        scn.collection.objects.link(tmp)
        tmp.parent = None
        tmp.matrix_world = world
        tmp.hide_render = False
        tmp.hide_viewport = False
        cam.matrix_world = Matrix.LocRotScale(center + rot @ Vector((0.0, 0.0, 1.0)), rot, None)
        scn.camera = cam
        r = scn.render
        r.engine = "BLENDER_WORKBENCH"
        r.resolution_x, r.resolution_y, r.resolution_percentage = wpx, hpx, 100
        r.film_transparent = True
        r.image_settings.file_format = "PNG"
        r.image_settings.color_mode = "RGBA"
        r.image_settings.color_depth = "8"
        r.filepath = png
        _set_attrs(r, use_compositing=False, use_sequencer=False, filter_size=1.0, use_file_extension=False)
        _set_attrs(scn.view_settings, view_transform="Standard", look="None")
        _set_attrs(scn.display, render_aa="16")
        _set_attrs(scn.display.shading, light="FLAT", color_type="SINGLE", single_color=(1.0, 1.0, 1.0), show_object_outline=False,
                   show_cavity=False, show_shadows=False, show_specular_highlight=False, show_xray=False)
        bpy.ops.render.render(write_still=True, scene=scn.name)
        if not os.path.exists(png):      # Blender мог дописать расширение: берём единственный PNG во временной папке
            found = [f for f in os.listdir(tmpdir) if f.lower().endswith(".png")]
            if not found:
                raise ValueError("Text '%s': Blender не записал рендер (папка %s)." % (obj.name, tmpdir))
            png = os.path.join(tmpdir, found[0])
        img = bpy.data.images.load(png)
        buf = np.empty(wpx * hpx * 4, dtype=np.float32)
        img.pixels.foreach_get(buf)
        alpha = buf[3::4].reshape(hpx, wpx).copy()     # строка 0 внизу, как у картинок Blender; на альфу премультипликация не влияет
    finally:
        if img is not None:
            bpy.data.images.remove(img)
        try:
            bpy.data.objects.remove(tmp, do_unlink=True)
            bpy.data.objects.remove(cam, do_unlink=True)
            bpy.data.cameras.remove(cam_data)
            bpy.data.scenes.remove(scn)
        except (RuntimeError, ReferenceError):
            pass
        try:
            for f in os.listdir(tmpdir):
                os.remove(os.path.join(tmpdir, f))
            os.rmdir(tmpdir)
        except OSError:
            pass
    if float(alpha.max()) < 0.01:
        return None
    return {"alpha": alpha, "center": center, "u": rot @ Vector((1.0, 0.0, 0.0)), "v": rot @ Vector((0.0, 1.0, 0.0)),
            "n": rot @ Vector((0.0, 0.0, 1.0)), "w_m": frame_w, "h_m": frame_h}


def world_bvh(objs):
    """BVH по треугольникам мешей (в мировых осях, с модификаторами), кроме самого меша надписей. None, если мешей нет"""
    from mathutils.bvhtree import BVHTree
    verts, tris = [], []
    dg = depsgraph()
    for o in objs:
        if o.type != "MESH" or o.name in (INS_MESH, LET_MESH):
            continue
        ev = o.evaluated_get(dg)
        me = ev.to_mesh()
        try:
            base = len(verts)
            mw = ev.matrix_world
            verts.extend(mw @ v.co for v in me.vertices)
            me.calc_loop_triangles()
            tris.extend((base + t.vertices[0], base + t.vertices[1], base + t.vertices[2]) for t in me.loop_triangles)
        finally:
            ev.to_mesh_clear()
    if not tris:
        return None
    return BVHTree.FromPolygons(verts, tris)


def text_lift(bvh, center, u, v, n, w_m, h_m):
    """Высота поверхности кузова над плоскостью надписи вдоль нормали n (м): наибольшая из сетки 3 x 3 лучей по кадру.
    Лучи идут от 0.5 м над плоскостью вниз; попадание дальше INS_HIT_MAX от плоскости не считается. None, если лучи ничего не нашли"""
    best = None
    for i in (-1, 0, 1):
        for j in (-1, 0, 1):
            p = center + u * (i * w_m / 2.0) + v * (j * h_m / 2.0)
            hit = bvh.ray_cast(p + n * 0.5, -n, 1.0)
            if hit[0] is None:
                continue
            h = (hit[0] - center).dot(n)
            if abs(h) > INS_HIT_MAX:
                continue
            best = h if best is None else max(best, h)
    return best


def collect_texts(scene, selected, prefix, src_collection=INS_SRC_COLLECTION):
    """Text для запекания: выделенные, все с префиксом имени и все, что уже лежат в коллекции исходников (повторный запуск пересобирает
    весь набор, а не только выделенное). Без повторов, по имени"""
    out = {}
    pre = (prefix or "").strip().lower()
    for o in scene.objects:
        if o.type != "FONT":
            continue
        in_src = any(c.name == src_collection for c in o.users_collection)
        if o in selected or in_src or (pre and o.name.lower().startswith(pre)):
            out[o.name] = o
    return [out[k] for k in sorted(out)]


def make_inscription_material(img):
    """Материал надписей: Principled, цвет и альфа из атласа, альфа-отсечение (glTF alphaMode MASK). Имя trim_inscriptions: не paint_*"""
    mat = bpy.data.materials.get(INS_MATERIAL) or bpy.data.materials.new(INS_MATERIAL)
    _set_attrs(mat, use_nodes=True)
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    tex = nt.nodes.new("ShaderNodeTexImage")
    tex.image = img
    tex.interpolation = "Linear"
    _set_attrs(tex, extension="EXTEND")
    out.location, bsdf.location, tex.location = (300, 0), (0, 0), (-320, 0)
    nt.links.new(tex.outputs["Color"], bsdf.inputs["Base Color"])
    nt.links.new(tex.outputs["Alpha"], bsdf.inputs["Alpha"])
    nt.links.new(bsdf.outputs["BSDF"], out.inputs["Surface"])
    bsdf.inputs["Roughness"].default_value = 0.8
    for key in ("Specular IOR Level", "Specular"):
        if key in bsdf.inputs:
            bsdf.inputs[key].default_value = 0.0
            break
    # Альфа-отсечение для экспортёра glTF: в Blender до 4.1 blend_method CLIP; в новых версиях свойство может быть устаревшим,
    # результат проверяет glb_preflight (alphaMode MASK) после экспорта
    _set_attrs(mat, blend_method="CLIP", alpha_threshold=0.5, shadow_method="NONE")
    return mat


def bake_inscriptions(scene, texts, mm_px, offset_mm, atlas_path):
    """Text -> один атлас PNG и меш INS_MESH из квадратов (ребёнок кузова) с материалом INS_MATERIAL; исходные Text уходят в коллекцию
    INS_SRC_COLLECTION. Возвращает отчёт [(ERROR|WARN|INFO, текст, имя объекта|None)]"""
    items = []

    def add(level, text, obj=None):
        items.append((level, text, obj.name if obj else None))

    bodies = find_body(scene)
    if len(bodies) != 1:
        add("ERROR", "Объектов с Custom Property role = body: %d, нужен ровно один (кузов)." % len(bodies))
        return items
    body = bodies[0]
    if not texts:
        add("ERROR", "Нет объектов Text: выделите их или назовите с префиксом из поля «Префикс имени».")
        return items

    rendered = []
    for t in texts:
        try:
            r = render_text_alpha(t, mm_px)
        except ValueError as e:
            add("ERROR", str(e), t)
            continue
        if r is None:
            add("WARN", "Text '%s' пустой или без видимых букв: пропущен." % t.name, t)
            continue
        r["obj"], r["color"] = t, text_color(t)
        plate = plate_from_props(t)
        if plate is not None:
            # табличка (I8c): плашка и рамка под текстом; квадрат растёт до размера плашки, цвет поля ячейки это цвет рамки
            comp = compose_plate(r["alpha"], r["color"], plate, mm_px)
            if comp is None:
                add("WARN", "Text '%s': с табличкой нет видимых букв, пропущен." % t.name, t)
                continue
            r["plate"], r["alpha"], r["rgb"], r["color"] = plate, comp["alpha"], comp["rgb"], plate["frame"]
            r["w_m"], r["h_m"] = comp["w"] * mm_px / 1000.0, comp["h"] * mm_px / 1000.0
            # центр квадрата в центре букв, а не кадра текста (кадр шире букв на поле и высоту строки)
            r["center"] = r["center"] + r["u"] * (comp["dx"] * mm_px / 1000.0) + r["v"] * (comp["dy"] * mm_px / 1000.0)
        rendered.append(r)
    if any(lv == "ERROR" for lv, _, _ in items):
        return items
    if not rendered:
        add("ERROR", "Ни у одного Text нет видимых букв.")
        return items

    sizes = [(r["alpha"].shape[1] + 2 * INS_GUTTER, r["alpha"].shape[0] + 2 * INS_GUTTER) for r in rendered]
    packed = pack_rects(sizes)
    if packed is None:
        add("ERROR", "Надписи не влезают в атлас %d x %d при %.1f мм/px: увеличьте «мм на пиксель» или уберите часть надписей." % (INS_ATLAS_MAX, INS_ATLAS_MAX, mm_px))
        return items
    pos, aw, ah = packed

    # Прежний результат убираем до построения BVH: он не должен прижимать надписи сам к себе
    old = bpy.data.objects.get(INS_MESH)
    if old is not None:
        old_me = old.data
        bpy.data.objects.remove(old, do_unlink=True)
        if old_me is not None and old_me.users == 0:
            bpy.data.meshes.remove(old_me)
    bvh = world_bvh(export_set(body))
    if bvh is None:
        add("WARN", "В модели нет мешей кузова: прижать надписи к поверхности нечем, квадраты стоят на плоскости Text со смещением %.1f мм." % offset_mm)

    verts, faces, uvs = [], [], []
    offset_m = offset_mm / 1000.0
    for r, (x, y) in zip(rendered, pos):
        t = r["obj"]
        a = r["alpha"]
        lift = text_lift(bvh, r["center"], r["u"], r["v"], r["n"], r["w_m"], r["h_m"]) if bvh is not None else None
        if bvh is not None and lift is None:
            add("WARN", "Text '%s': лучи не нашли поверхность кузова ближе %d см от плоскости надписи. Квадрат остался на плоскости Text со смещением %.1f мм: "
                        "положите Text на борт (плоскость надписи у поверхности)." % (t.name, int(INS_HIT_MAX * 100), offset_mm), t)
        c = r["center"] + r["n"] * ((lift or 0.0) + offset_m)
        hw, hh = r["w_m"] / 2.0, r["h_m"] / 2.0
        base = len(verts)
        for sx, sy in ((-1, -1), (1, -1), (1, 1), (-1, 1)):
            verts.append(tuple(c + r["u"] * (sx * hw) + r["v"] * (sy * hh)))
        faces.append((base, base + 1, base + 2, base + 3))
        u0, v0, u1, v1 = uv_rect(x, y, a.shape[1], a.shape[0], aw, ah)
        uvs.extend(((u0, v0), (u1, v0), (u1, v1), (u0, v1)))
        body_txt = (t.data.body or "").replace("\n", " / ")
        pl = r.get("plate")
        add("INFO", "Надпись '%s' («%s»)%s: %.1f x %.1f см, %d x %d px (%.1f мм/px), поднята на %.1f мм над поверхностью%s." %
            (t.name, body_txt[:40], (" на табличке фон %s, рамка %s %.1f см" % ("нет" if pl["bg"] is None else rgb_hex(pl["bg"]), rgb_hex(pl["frame"]), pl["frame_mm"] / 10.0)) if pl else "",
             r["w_m"] * 100.0, r["h_m"] * 100.0, a.shape[1], a.shape[0], mm_px,
             (lift or 0.0) * 1000.0 + offset_mm, "" if lift is not None or bvh is None else " (от плоскости Text)"), t)
    if offset_mm < INS_OFFSET_MIN_MM:
        add("WARN", "Смещение %.2f мм меньше %.1f мм: на расстоянии квадраты сливаются с кузовом (z-fighting, мерцание). Поставьте 2-3 мм." % (offset_mm, INS_OFFSET_MIN_MM))

    atlas = compose_atlas(rendered, pos, aw, ah)
    os.makedirs(os.path.dirname(atlas_path) or ".", exist_ok=True)
    with open(atlas_path, "wb") as f:
        f.write(png_bytes(atlas))
    name = os.path.basename(atlas_path)
    for im in list(bpy.data.images):
        if im.name == name:
            bpy.data.images.remove(im)
    img = bpy.data.images.load(atlas_path, check_existing=False)
    img.name = name
    img.colorspace_settings.name = "sRGB"
    _set_attrs(img, alpha_mode="STRAIGHT")
    img.pack()
    mat = make_inscription_material(img)

    me = bpy.data.meshes.new(INS_MESH)
    me.from_pydata(verts, [], faces)
    me.materials.append(mat)
    layer = me.uv_layers.new(name="UV1")
    for k, uv in enumerate(uvs):
        layer.data[k].uv = uv
    me.update()
    ob = bpy.data.objects.new(INS_MESH, me)
    (body.users_collection[0] if body.users_collection else scene.collection).objects.link(ob)
    ob.parent = body
    ob.matrix_parent_inverse = body.matrix_world.inverted()     # вершины заданы в мировых осях

    col = bpy.data.collections.get(INS_SRC_COLLECTION)
    if col is None:
        col = bpy.data.collections.new(INS_SRC_COLLECTION)
        scene.collection.children.link(col)
    _set_attrs(col, hide_render=True)
    for r in rendered:
        t = r["obj"]
        mw = t.matrix_world.copy()
        t.parent = None
        t.matrix_world = mw
        for c in list(t.users_collection):
            c.objects.unlink(t)
        col.objects.link(t)

    add("INFO", "Итог: %d надписей, меш '%s' (%d треугольников), материал '%s' (не paint_*: не перекрашивается), атлас %d x %d px, около %.0f КБ с мипами, файл %s." %
        (len(rendered), INS_MESH, 2 * len(rendered), INS_MATERIAL, aw, ah, atlas_memory_kb(aw, ah), atlas_path))
    add("INFO", "Исходные Text перенесены в коллекцию %s (в экспорт не идут). Чтобы изменить надпись, правьте Text там и нажмите кнопку снова: меш и атлас пересоберутся." % INS_SRC_COLLECTION)
    return items


# ---------------------------------------------------------------- Надписи: Text в экономный меш (ATTN_22 I6)

LET_MESH = "Lettering"                    # один меш со всеми объёмными надписями, ребёнок кузова
LET_MATERIAL = "trim_lettering"           # не paint_*: не перекрашивается; один материал на весь меш
LET_SRC_COLLECTION = "EC_text3d_src"      # исходные Text после преобразования (отдельно от EC_text_src атласа I5)
LET_TRI_WARN = 2000                       # треугольников надписей, с которых предупреждаем (поле в панели, значение по умолчанию)
LET_SHARE_WARN = 0.10                     # доля треугольников модели, с которой предупреждает glb_preflight
LET_SMALL_M = 0.20                        # мельче 20 см (высота кадра надписи): выгоднее «Текст в текстуру»


def srgb_to_linear(c):
    c = max(0.0, min(1.0, float(c)))
    return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4


def poly_tris(poly):
    """Число треугольников многоугольника из n вершин при триангуляции"""
    return max(0, len(poly) - 2)


def strip_back_caps(verts, polys, depth):
    """Убирает грани, смотрящие вниз (-Z, задняя крышка и вторая сторона плоского текста: они прижаты к кузову и не видны), выбрасывает
    ставшие ненужными вершины; при толщине больше 0 сдвигает меш так, чтобы задняя плоскость лежала на Z=0 (буквы растут от поверхности).
    verts: [(x, y, z)], polys: [(i, j, k, ...)]. Возвращает (verts, polys)"""
    keep = []
    for p in polys:
        nx = ny = nz = 0.0
        for k in range(len(p)):
            a, b = verts[p[k]], verts[p[(k + 1) % len(p)]]
            nx += (a[1] - b[1]) * (a[2] + b[2])
            ny += (a[2] - b[2]) * (a[0] + b[0])
            nz += (a[0] - b[0]) * (a[1] + b[1])
        ln = math.sqrt(nx * nx + ny * ny + nz * nz)
        if ln > 1e-18 and nz / ln < -0.9:
            continue
        keep.append(p)
    used = sorted({i for p in keep for i in p})
    remap = {old: new for new, old in enumerate(used)}
    nv = [verts[i] for i in used]
    if depth > 0 and nv:
        z0 = min(v[2] for v in nv)
        nv = [(v[0], v[1], v[2] - z0) for v in nv]
    return nv, [tuple(remap[i] for i in p) for p in keep]


def text_frame(obj):
    """Плоскость Text в мире: центр кадра, оси надписи (u вправо, v вверх, n наружу), размеры кадра в метрах"""
    world = obj.matrix_world.copy()
    loc, rot, scl = world.decompose()
    x0, x1, y0, y1 = text_bounds(obj)
    sx, sy = abs(scl.x), abs(scl.y)
    center = loc + rot @ Vector(((x0 + x1) / 2.0 * sx, (y0 + y1) / 2.0 * sy, 0.0))
    return {"world": world, "sx": sx, "center": center, "u": rot @ Vector((1.0, 0.0, 0.0)), "v": rot @ Vector((0.0, 1.0, 0.0)),
            "n": rot @ Vector((0.0, 0.0, 1.0)), "w_m": (x1 - x0) * sx, "h_m": (y1 - y0) * sy}


def text_to_mesh_data(scene, obj, res, depth_m):
    """Text в многоугольники (локальные оси Text): временная копия данных кривой с заданным разрешением и толщиной, Text не меняется.
    Возвращает (verts, polys) после strip_back_caps"""
    cu = obj.data.copy()
    tmp = None
    me = None
    try:
        sx = max(abs(obj.matrix_world.to_scale().x), 1e-6)
        _set_attrs(cu, resolution_u=res, extrude=depth_m / sx / 2.0, bevel_depth=0.0, bevel_resolution=0,
                   fill_mode="BOTH" if depth_m > 0 else "FRONT")
        tmp = bpy.data.objects.new("EC_text3d_tmp", cu)
        scene.collection.objects.link(tmp)
        bpy.context.view_layer.update()
        ev = tmp.evaluated_get(depsgraph())
        me = bpy.data.meshes.new_from_object(ev)
        verts = [tuple(v.co) for v in me.vertices]
        polys = [tuple(p.vertices) for p in me.polygons]
    finally:
        if tmp is not None:
            bpy.data.objects.remove(tmp, do_unlink=True)
        bpy.data.curves.remove(cu)
        if me is not None:
            bpy.data.meshes.remove(me)
    return strip_back_caps(verts, polys, depth_m)


def make_lettering_material(color_srgb):
    """Материал объёмных надписей: Principled, плоский цвет, непрозрачный. Имя trim_lettering: не paint_*"""
    mat = bpy.data.materials.get(LET_MATERIAL) or bpy.data.materials.new(LET_MATERIAL)
    _set_attrs(mat, use_nodes=True)
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    out.location = (300, 0)
    nt.links.new(bsdf.outputs["BSDF"], out.inputs["Surface"])
    bsdf.inputs["Base Color"].default_value = tuple(srgb_to_linear(c) for c in color_srgb) + (1.0,)
    bsdf.inputs["Roughness"].default_value = 0.8
    for key in ("Specular IOR Level", "Specular"):
        if key in bsdf.inputs:
            bsdf.inputs[key].default_value = 0.0
            break
    _set_attrs(mat, diffuse_color=tuple(srgb_to_linear(c) for c in color_srgb) + (1.0,))
    return mat


def bake_lettering(scene, texts, res, depth_mm, offset_mm, tri_limit):
    """Text -> один меш LET_MESH (ребёнок кузова) с материалом LET_MATERIAL; исходные Text в коллекцию LET_SRC_COLLECTION.
    Возвращает отчёт [(ERROR|WARN|INFO, текст, имя объекта|None)]"""
    items = []

    def add(level, text, obj=None):
        items.append((level, text, obj.name if obj else None))

    bodies = find_body(scene)
    if len(bodies) != 1:
        add("ERROR", "Объектов с Custom Property role = body: %d, нужен ровно один (кузов)." % len(bodies))
        return items
    body = bodies[0]
    if not texts:
        add("ERROR", "Нет объектов Text: выделите их или назовите с префиксом из поля «Префикс имени» (блок «Text в меш»).")
        return items

    old = bpy.data.objects.get(LET_MESH)
    if old is not None:
        old_me = old.data
        bpy.data.objects.remove(old, do_unlink=True)
        if old_me is not None and old_me.users == 0:
            bpy.data.meshes.remove(old_me)

    depth_m = depth_mm / 1000.0
    offset_m = offset_mm / 1000.0
    bvh = world_bvh(export_set(body))
    if bvh is None:
        add("WARN", "В модели нет мешей кузова: прижать надписи к поверхности нечем, меш стоит на плоскости Text со смещением %.1f мм." % offset_mm)

    all_verts, all_polys, colors, total = [], [], [], 0
    for t in texts:
        fr = text_frame(t)
        if fr["w_m"] < 1e-4 or fr["h_m"] < 1e-4:
            add("WARN", "Text '%s' пустой: пропущен." % t.name, t)
            continue
        verts, polys = text_to_mesh_data(scene, t, res, depth_m)
        if not polys:
            add("WARN", "Text '%s': после преобразования граней нет, пропущен." % t.name, t)
            continue
        lift = text_lift(bvh, fr["center"], fr["u"], fr["v"], fr["n"], fr["w_m"], fr["h_m"]) if bvh is not None else None
        if bvh is not None and lift is None:
            add("WARN", "Text '%s': лучи не нашли поверхность кузова ближе %d см от плоскости надписи. Меш остался на плоскости Text со смещением %.1f мм: "
                        "положите Text на борт (плоскость надписи у поверхности)." % (t.name, int(INS_HIT_MAX * 100), offset_mm), t)
        shift = fr["n"] * ((lift or 0.0) + offset_m)
        base = len(all_verts)
        for v in verts:
            w = fr["world"] @ Vector(v) + shift
            all_verts.append((w[0], w[1], w[2]))
        all_polys.extend(tuple(base + i for i in p) for p in polys)
        n_tri = sum(poly_tris(p) for p in polys)
        total += n_tri
        colors.append((t, text_color(t)))
        body_txt = (t.data.body or "").replace("\n", " / ")
        add("INFO", "Надпись '%s' («%s»): %d треугольников, %.1f x %.1f см, толщина %.0f мм, разрешение кривых %d." %
            (t.name, body_txt[:40], n_tri, fr["w_m"] * 100.0, fr["h_m"] * 100.0, depth_mm, res), t)
        if fr["h_m"] < LET_SMALL_M:
            add("WARN", "Text '%s': высота кадра %.1f см, мельче %d см. Для такой надписи выгоднее «Текст в текстуру» (2 треугольника вместо %d, ровная на любом расстоянии)." %
                (t.name, fr["h_m"] * 100.0, int(LET_SMALL_M * 100), n_tri), t)
    if not all_polys:
        add("ERROR", "Ни у одного Text нет граней.")
        return items
    if offset_mm < INS_OFFSET_MIN_MM and depth_mm <= 0:
        add("WARN", "Смещение %.2f мм меньше %.1f мм у плоского текста: на расстоянии буквы сливаются с кузовом (z-fighting, мерцание). Поставьте 2-3 мм или толщину." % (offset_mm, INS_OFFSET_MIN_MM))
    if len({tuple(round(c, 3) for c in col) for _, col in colors}) > 1:
        add("WARN", "У Text разные цвета, а материал один (%s): взят цвет '%s'. Разноцветные надписи запекайте в атлас («Текст в текстуру»)." % (LET_MATERIAL, colors[0][0].name))

    me = bpy.data.meshes.new(LET_MESH)
    me.from_pydata(all_verts, [], all_polys)
    me.materials.append(make_lettering_material(colors[0][1]))
    me.update()
    ob = bpy.data.objects.new(LET_MESH, me)
    (body.users_collection[0] if body.users_collection else scene.collection).objects.link(ob)
    ob.parent = body
    ob.matrix_parent_inverse = body.matrix_world.inverted()     # вершины заданы в мировых осях

    col = bpy.data.collections.get(LET_SRC_COLLECTION)
    if col is None:
        col = bpy.data.collections.new(LET_SRC_COLLECTION)
        scene.collection.children.link(col)
    _set_attrs(col, hide_render=True)
    for t, _ in colors:
        mw = t.matrix_world.copy()
        t.parent = None
        t.matrix_world = mw
        for c in list(t.users_collection):
            c.objects.unlink(t)
        col.objects.link(t)

    model_tris = sum(tri_count(o) for o in export_set(body) if o.type == "MESH" and o.name != LET_MESH)
    share = 100.0 * total / max(1, model_tris + total)
    add("INFO", "Итог: %d надписей, %d треугольников надписей (%.1f%% модели, без надписей в модели %d), меш '%s', материал '%s' (не перекрашивается). "
                "Исходные Text перенесены в коллекцию %s (в экспорт не идут): правьте их там и нажмите кнопку снова." %
        (len(colors), total, share, model_tris, LET_MESH, LET_MATERIAL, LET_SRC_COLLECTION))
    if total > tri_limit:
        add("WARN", "Надписи занимают %d треугольников, порог %d (%.1f%% модели). Уменьшите «разрешение кривых» (минимум 1-2), толщину 0 или переведите мелкие надписи "
                    "в «Текст в текстуру»." % (total, tri_limit, share))
    return items


# ---------------------------------------------------------------- Blender: свойства, операторы, панель

class ECSettings(bpy.types.PropertyGroup):
    kind: EnumProperty(name="Вид", items=[("trains", "Подвижной состав", ""), ("buildings", "Здание", "")], default="trains")
    models_dir: StringProperty(name="Путь экспорта", description="Куда экспортировать: <путь>/<имя .blend>/<имя .blend>.glb (каталог data/models репозитория)",
                               subtype="DIR_PATH", default=DEFAULT_MODELS_DIR)
    gauge: FloatProperty(name="Колея", description="Расстояние между внутренними гранями рельсов, единицы игры", default=GAUGE, min=0.5, max=4.0, precision=3)
    name_prefix: StringProperty(name="Префикс", description="Префикс для кнопок «Префикс +» и «Префикс -»: добавляет или убирает его в именах выделенных объектов (пакетное переименование, как Ctrl+F2). Объекты с именем EC_ref_* считаются эталоном: в проверку «рядом с кузовом» и в экспорт не входят", default="EC_ref_")
    buffer_h: FloatProperty(name="Высота буферов", description="Ось буферов над головкой рельса, единицы игры (1 единица = 1 см модели), NEM 303: 12.2 мм в H0 = 1.22",
                            default=BUFFER_H, min=0.5, max=2.0, precision=3)
    wheel_d: FloatProperty(name="Диаметр колеса", description="Для эталонных колёсных пар", default=1.0, min=0.3, max=3.0, precision=3)
    wheel_ys: StringProperty(name="Колёсные пары по Y", description="Положения колёсных пар вдоль вагона через запятую (+Y нос)", default="-5, -3.5, 3.5, 5")
    role: StringProperty(name="Роль", description="Custom Property role для выделенных объектов", default="")
    role_preset: EnumProperty(name="Шаблон", items=ROLE_PRESETS, default="body")
    mech_id: StringProperty(name="Id механизма", description="Имя действия станет mech_<id>", default="door_l")
    unit_frame: BoolProperty(name="Активный это рама узла", description="При создании узла активный объект становится рамой узла (role frame_<n>), остальные выделенные колёсными парами", default=False)
    copy_center: BoolProperty(name="Origin в центр габарита", description="Для копий колёсных пар: origin в центр оси (центр габарита)", default=True)
    cycle_id: StringProperty(name="Id цикла", description="Действие цикла привода станет mech_<id>", default="drive")
    mech_frames: IntProperty(name="Кадров хода", description="Длина хода механизма в кадрах (24 кадра = 1 с при 24 к/с)", default=24, min=2, max=600)
    plane_w: FloatProperty(name="Ширина плоскостей", description="По X, единицы игры", default=8.0, min=1.0, max=60.0, precision=1)
    plane_legacy: BoolProperty(name="Старая высота 1.061", description="Третья плоскость на Z=-1.061 (прежняя высота буферов) для моделей, ещё не переделанных под 1.22. Временно: уберём после переделки", default=True)
    plane_l: FloatProperty(name="Длина плоскостей", description="По Y, единицы игры (по умолчанию как рельсы эталона)", default=RAIL_LEN, min=1.0, max=100.0, precision=1)
    scale_src: EnumProperty(name="Что измерять", description="Источник измеряемого размера модели",
                            items=[("VERTS", "Две вершины", "Расстояние между двумя выделенными вершинами активного меша (Edit Mode)"),
                                   ("VERTS_Z", "Две вершины, по вертикали", "Только разность высот Z двух выделенных вершин: вертикальную грань строить не нужно (центр буфера и точка на уровне рельса)"),
                                   ("OBJS_Z", "Два объекта, по вертикали", "Разность высот Z начал координат двух выбранных объектов (например, двух пустышек: метка центра буфера и метка рельса)"),
                                   ("BUF_SPAN", "Буферы: расстояние (авто)", "Расстояние между центрами буферов по ширине (по X): размах центров мешей с ролью buffer_*"),
                                   ("BUF_WHEELS", "Буфер - рельс (авто)", "От центра буферов (роли buffer_*) до низа колёс (роли wheel_<n>_<k>): высота оси буфера над рельсом. Нужны меши с этими ролями"),
                                   ("BODY_Y", "Длина модели (Y)", "Габарит всех мешей модели по Y в покое: длина по буферам"),
                                   ("BODY_X", "Ширина модели (X)", "Габарит по X"), ("BODY_Z", "Высота модели (Z)", "Габарит по Z")], default="VERTS")
    scale_factor: FloatProperty(name="Множитель", description="Во сколько раз масштабировать модель. «Измерить» записывает сюда результат (его можно поправить руками), «Масштабировать модель» берёт число отсюда и после применения ставит 1",
                                default=1.0, min=0.05, max=20.0, precision=5, step=1)
    scale_preset: EnumProperty(name="Известный размер", description="Размер, который должен получиться",
                               items=[(k, v[0], v[3]) for k, v in SCALE_PRESETS.items()] + [("CUSTOM", "Своё значение", "Свой размер в мм модели H0: диаметр колеса по кругу катания и другие")],
                               default="GAUGE")
    scale_value: FloatProperty(name="Значение, мм модели H0", description="Свой известный размер в мм модели H0 (метры прототипа переведите: мм = м × 1000 / 87)", default=20.0, min=0.001, max=1000.0, precision=3)
    pan_kind: EnumProperty(name="Тип", description="Одноплечевой (Z-образный, колено в сторону) или ромб (две пары рычагов, ножницы)",
                           items=[("SINGLE", "Одноплечевой", ""), ("DIAMOND", "Ромб (ножницы)", "")], default="SINGLE")
    pan_system: EnumProperty(name="Система", description="NEM 201 и 202: Breit (DB, ÖBB: широкий полоз 1.95 м, нужная ширина вставки 18 мм) или Schmal (SBB, FS, SNCF: полоз 1.45 м, 10 мм)",
                             items=[("WIDE", "Breit (широкий)", ""), ("NARROW", "Schmal (узкий)", "")], default="WIDE")
    pan_n: IntProperty(name="Номер", description="Номер пантографа: роли pantograph_<n>, pantograph_head_<n> и действие mech_pantograph_<n>. Повторное создание с тем же номером заменяет прежний", default=1, min=1, max=9)
    pan_y0: FloatProperty(name="Положение по Y", description="Где на крыше стоит ось нижнего шарнира: Y в осях модели (+Y нос)", default=0.0, min=-40.0, max=40.0, precision=3)
    pan_roof_z: FloatProperty(name="Верх крыши Z", description="Z верха крыши в осях модели. 0: взять верх самого высокого меша кузова", default=0.0, min=-5.0, max=10.0, precision=3)
    pan_base_h: FloatProperty(name="Основание", description="Высота оси шарниров над крышей (изоляторы и рама), единицы игры; не меньше 0.32 м прототипа", default=_m(0.4), min=PAN_BASE_MIN, max=_m(1.5), precision=2)
    pan_knee: EnumProperty(name="Колено", description="Одноплечевой: в какую сторону смотрит колено", items=[("-1", "Назад (-Y)", ""), ("1", "Вперёд (+Y)", "")], default="-1")
    pan_work_rail: FloatProperty(name="Контакт над рельсом", description="Высота контактной вставки над головкой рельса в рабочем положении, единицы игры (1 единица = 10 мм модели). По умолчанию NEM 201 HF2: 69 мм в H0 = 6.9 (HF1..HF3: 6.0..7.3; рабочая зона NEM 202: 6.0..7.5)",
                                 default=NEM_WIRE[1], min=NEM_WORK[0], max=NEM_WORK[1], precision=3)
    pan_a_work: FloatProperty(name="Рабочий угол, °", description="Угол нижнего рычага над горизонталью в рабочем положении: по нему подбирается длина рычага (если «Длина рычага» 0). Меньше градусов, длиннее рычаг", default=30.0, min=15.0, max=60.0, precision=1)
    pan_arm_len: FloatProperty(name="Длина рычага", description="Единицы игры. 0: подобрать по рабочему углу (0.8..2.4 м прототипа)", default=0.0, min=0.0, max=_m(2.4), precision=2)
    pan_keys: BoolProperty(name="Сразу ключи подъёма", description="Создать действие mech_pantograph_<n>: покой на кадре 0, рабочее положение на кадре «Кадров хода» (Blender 4.4+)", default=True)
    wrap: IntProperty(name="Перенос строк", description="Ширина строки отчёта в панели, символов (подберите под ширину панели)", default=46, min=24, max=200)
    show_info: BoolProperty(name="Показывать INFO", description="В панели показывать и справочные строки (габариты, заготовки конфигов); в окне и буфере обмена они есть всегда", default=False)
    brush: BoolProperty(name="Нужна кисть (UV2)", description="Отсутствие второй UV-карты считать предупреждением", default=False)
    uv2_res: EnumProperty(name="Слой кисти", description="Разрешение слоя краски, для которого считается поле между островами UV2 и тексель в отчёте",
                          items=[("1024", "1024", ""), ("2048", "2048", "")], default="1024")
    uv2_rebuild: BoolProperty(name="Пересоздать UV2", description="«Создать UV1/UV2» заново развернёт и уже существующую UV2 (Smart UV Project), "
                              "общий атлас придётся упаковать снова. Выключено: существующие карты не трогаются", default=False)
    uv2_weight_value: FloatProperty(name="uv2_weight", description="Значение Custom Property uv2_weight для выделенных объектов: множитель линейной плотности UV2 "
                                    "(2 вдвое больше текселей на метр, 0.25 вчетверо меньше)", default=0.25, min=0.05, max=8.0, precision=2)
    ins_mm_px: FloatProperty(name="мм на пиксель", description="Чёткость надписей при запекании «Текст в текстуру»: сколько миллиметров поверхности в одном пикселе атласа. "
                             "5 мм: буква 10 см это 20 px; 10 мм приемлемо на всех размерах (ATTN_22 Q21), меньше значение, больше атлас",
                             default=5.0, min=1.0, max=30.0, precision=1)
    ins_offset_mm: FloatProperty(name="Смещение, мм", description="Насколько квадрат надписи приподнят над поверхностью кузова (по лучу к ближайшей грани). "
                                 "Меньше 1 мм вдали сливается с кузовом (z-fighting); 2-3 мм не видно сбоку", default=3.0, min=0.2, max=20.0, precision=1)
    plate_bg: FloatVectorProperty(name="Фон", subtype="COLOR_GAMMA", size=3, min=0.0, max=1.0, default=(1.0, 1.0, 1.0),
                                  description="Цвет плашки таблички (sRGB, как на экране)")
    plate_frame: FloatVectorProperty(name="Рамка", subtype="COLOR_GAMMA", size=3, min=0.0, max=1.0, default=(0.0, 0.0, 0.0),
                                     description="Цвет рамки таблички")
    plate_nofill: BoolProperty(name="Без фона", description="Только рамка и текст: внутри рамки прозрачно (цвет фона не используется)", default=False)
    plate_frame_cm: FloatProperty(name="Рамка, см", description="Толщина рамки; 0: без рамки (в свойстве объекта plate_frame_mm хранятся мм)", default=1.0, min=0.0, max=PLATE_FRAME_MM_MAX / 10.0, precision=1)
    plate_pad_cm: FloatProperty(name="Поля, см", description="Расстояние от букв до рамки: со всех сторон одинаково", default=3.0, min=0.0, max=PLATE_PAD_CM_MAX, precision=1)
    plate_radius_cm: FloatProperty(name="Скругление, см", description="Радиус углов таблички", default=2.0, min=0.0, max=PLATE_RADIUS_CM_MAX, precision=1)
    ins_prefix: StringProperty(name="Префикс имени", description="Объекты Text с таким началом имени запекаются без выделения (вместе с выделенными и теми, что уже лежат в коллекции исходников)",
                               default="ins_")
    txm_prefix: StringProperty(name="Префикс имени", description="Text с таким началом имени превращаются в меш без выделения (вместе с выделенными и теми, что уже лежат в коллекции EC_text3d_src)", default="txm_")
    txm_res: IntProperty(name="Разрешение кривых", description="Отрезков на сегмент кривой буквы: 3 по умолчанию, 1-2 грубее (острые углы букв остаются острыми, дуги становятся ломаными), 4 и больше дороже; число треугольников покажет отчёт",
                         default=3, min=1, max=12)
    txm_depth_mm: FloatProperty(name="Толщина, мм", description="Толщина букв. 0: плоский текст, только лицевая грань; больше 0: буквы растут от поверхности наружу (задняя грань убирается)",
                                default=0.0, min=0.0, max=300.0, precision=1)
    txm_tri_limit: IntProperty(name="Порог треугольников", description="Выше этого числа треугольников надписей отчёт даёт предупреждение", default=LET_TRI_WARN, min=100, max=50000)
    uv2_margin_px: FloatProperty(name="Поле UV2, px", description="Поле между островами UV2 в пикселях слоя. Много мелких островов (тысячи): 1 и меньше, "
                                 "иначе поля съедают лист и острова становятся крошечными", default=1.0, min=0.0, max=8.0, precision=2)


class EC_OT_check(bpy.types.Operator):
    bl_idname = "ec.check"
    bl_label = "Проверить модель"
    bl_description = "Проверка по правилам 0_ATTN_24. Отчёт появляется в панели, копируется в буфер обмена и пишется в текст EC_report"

    def execute(self, context):
        s = settings(context.scene)
        items = check_model(context.scene, s.buffer_h, s.kind, s.brush)
        text = format_report(items)
        copied = publish_report("Проверка модели", text, REPORT_TEXT)
        e, w, i = summarize(items)
        self.report({"ERROR"} if e else ({"WARNING"} if w else {"INFO"}),
                    "ERROR %d, WARN %d, INFO %d. %s" % (e, w, i, "Отчёт скопирован в буфер обмена" if copied else "Отчёт в тексте EC_report"))
        print(text)
        return {"FINISHED"}


class EC_OT_show_report(bpy.types.Operator):
    bl_idname = "ec.show_report"
    bl_label = "Показать отчёт"
    bl_description = "Весь последний отчёт крупным окном (без обрезки)"

    def invoke(self, context, event):
        try:
            return context.window_manager.invoke_props_dialog(self, width=900, confirm_text="Закрыть")
        except TypeError:
            return context.window_manager.invoke_props_dialog(self, width=900)

    def draw(self, context):
        lay = self.layout
        lay.label(text=LAST["title"] or "Отчёта ещё нет")
        order = {"ERROR": 0, "WARN": 1, "INFO": 2, "SUMMARY": 3}
        for lv, tx in sorted(LAST["lines"], key=lambda x: order[x[0]]):
            draw_wrapped(lay, lv, tx, 118)

    def execute(self, context):
        return {"FINISHED"}


class EC_OT_copy_report(bpy.types.Operator):
    bl_idname = "ec.copy_report"
    bl_label = "Копировать отчёт"
    bl_description = "Копирует весь последний отчёт в буфер обмена (потом Ctrl+V в чат или файл)"

    def execute(self, context):
        if not LAST["text"]:
            self.report({"WARNING"}, "Отчёта ещё нет: нажмите «Проверить модель»")
            return {"CANCELLED"}
        if copy_to_clipboard(LAST["text"]):
            self.report({"INFO"}, "Отчёт скопирован в буфер обмена (%d строк)" % len(LAST["text"].splitlines()))
            return {"FINISHED"}
        self.report({"WARNING"}, "Не удалось записать в буфер обмена: откройте отчёт кнопкой «В Text» и скопируйте из редактора")
        return {"CANCELLED"}


class EC_OT_open_report(bpy.types.Operator):
    bl_idname = "ec.open_report"
    bl_label = "Открыть в Text"
    bl_description = "Открывает последний отчёт в новом окне с редактором Text (можно выделять и копировать)"

    def execute(self, context):
        if not LAST["text"]:
            self.report({"WARNING"}, "Отчёта ещё нет: нажмите «Проверить модель»")
            return {"CANCELLED"}
        if open_text_window(LAST["block"]):
            return {"FINISHED"}
        self.report({"WARNING"}, "Окно не открылось. Отчёт в текстовом блоке %s: переключите любую область на Text Editor" % LAST["block"])
        return {"CANCELLED"}


class EC_OT_set_role(bpy.types.Operator):
    bl_idname = "ec.set_role"
    bl_label = "Назначить роль выделенным"
    bl_description = "Записывает Custom Property role на выделенные объекты (на объект, не на данные меша)"
    use_preset: BoolProperty(default=False)

    def execute(self, context):
        s = settings(context.scene)
        role = s.role_preset if self.use_preset else s.role.strip()
        if not ROLE_RE.match(role or ""):
            self.report({"ERROR"}, "Роль '%s' не подходит: a-z, 0-9, _, начинается с буквы" % role)
            return {"CANCELLED"}
        n = 0
        for o in context.selected_objects:
            o["role"] = role
            n += 1
        self.report({"INFO"}, "role = %s у %d объектов" % (role, n))
        return {"FINISHED"}


class EC_OT_clear_role(bpy.types.Operator):
    bl_idname = "ec.clear_role"
    bl_label = "Удалить роль"
    bl_description = "Удаляет Custom Property role у выделенных объектов (и с данных меша, если роль попала туда по ошибке)"

    def execute(self, context):
        n = 0
        for o in context.selected_objects:
            hit = False
            if "role" in o.keys():
                del o["role"]
                hit = True
            data = getattr(o, "data", None)
            if data is not None and hasattr(data, "keys") and "role" in data.keys():
                del data["role"]
                hit = True
            n += 1 if hit else 0
        self.report({"INFO"}, "Роль удалена у %d объектов" % n)
        return {"FINISHED"}


class EC_OT_add_buffers(bpy.types.Operator):
    bl_idname = "ec.add_buffers"
    bl_label = "Создать пустышку буфера"
    bl_description = "Добавляет пустышку buffer_1 на ось буфера (Z=0, по центру, нос кузова). Если роль buffer* уже есть, ничего не создаёт. Её можно сдвинуть на реальную ось"

    def execute(self, context):
        made, err = add_buffer_empties(context.scene)
        if err:
            self.report({"ERROR"}, err)
            return {"CANCELLED"}
        self.report({"INFO"}, "Создано: %s" % (", ".join(made) if made else "ничего (роль buffer* уже есть)"))
        return {"FINISHED"}


class EC_OT_make_uvs(bpy.types.Operator):
    bl_idname = "ec.make_uvs"
    bl_label = "Создать UV1/UV2"
    bl_description = "Кузову и вложенным мешам доводит UV-карты до двух: UV1 (Smart UV Project, если карт нет) и UV2 для кисти (Smart UV Project с малым полем, без перекрытий). Существующие карты не трогает, пока не включено «Пересоздать UV2»"

    def execute(self, context):
        made, problems = ensure_uvs(context.scene, settings(context.scene).uv2_rebuild)
        if problems:
            self.report({"WARNING"}, "Не удалось: %s" % "; ".join(problems))
        else:
            self.report({"INFO"}, "Создано: %s" % ("; ".join(made) if made else "ничего (у всех мешей уже две карты и больше)"))
        return {"FINISHED"}


class EC_OT_remove_uv2(bpy.types.Operator):
    bl_idname = "ec.remove_uv2"
    bl_label = "Удалить UV2"
    bl_description = "Убирает вторую UV-карту (UV2) у всех мешей модели. UV1 не трогает. Потом «Создать UV1/UV2» разворачивает UV2 заново"

    def execute(self, context):
        done = remove_uv2(context.scene)
        self.report({"INFO"}, "UV2 удалена у мешей: %d%s" % (len(done), (" (" + ", ".join(done[:6]) + (", ..." if len(done) > 6 else "") + ")") if done else ""))
        return {"FINISHED"}


class EC_OT_add_uv2_weight(bpy.types.Operator):
    bl_idname = "ec.add_uv2_weight"
    bl_label = "Добавить свойство"
    bl_description = "Записывает Custom Property uv2_weight (значение из поля слева) всем выделенным объектам. Вес учитывается в «UV2: общий атлас»"

    def execute(self, context):
        objs = list(context.selected_objects)
        if not objs:
            self.report({"WARNING"}, "Ничего не выделено")
            return {"CANCELLED"}
        v = settings(context.scene).uv2_weight_value
        n = add_uv2_weight(objs, v)
        self.report({"INFO"}, "uv2_weight = %.2f записано объектам: %d" % (v, n))
        return {"FINISHED"}


class EC_OT_pack_uv2(bpy.types.Operator):
    bl_idname = "ec.pack_uv2"
    bl_label = "UV2: общий атлас"
    bl_description = ("Все меши модели: вторая UV-карта (UV2) получает одну плотность текселей и упаковывается в один общий лист без перекрытий. "
                      "Поле между островами берётся из поля «Поле UV2, px», плотность меша умножается на Custom Property uv2_weight (1 по умолчанию). "
                      "Нужно кисти Library: слой краски один на всю модель. Сначала «Применить трансформы» и «Создать UV1/UV2». Меняет только UV2")

    def execute(self, context):
        s = settings(context.scene)
        n, problems, weights = pack_shared_uv2(context.scene, s.uv2_margin_px, int(s.uv2_res))
        if problems:
            self.report({"WARNING"}, "Не удалось: %s" % "; ".join(problems))
            return {"CANCELLED"}
        text = format_uv2_stats(uv2_stats(context.scene), (int(s.uv2_res), 2048 if s.uv2_res == "1024" else 1024))
        if weights:
            text += "\nВеса uv2_weight: " + "; ".join(weights)
        publish_report("UV2: общий атлас", text, UV2_REPORT_TEXT)
        self.report({"INFO"}, "UV2 упакована в общий атлас: мешей %d. %s Экспортируйте модель заново и проверьте её (кнопка проверки или glb_preflight.py --brush)" % (n, text.splitlines()[0]))
        return {"FINISHED"}


class EC_OT_uv2_report(bpy.types.Operator):
    bl_idname = "ec.uv2_report"
    bl_label = "UV2: отчёт"
    bl_description = "Сколько листа UV2 занято, какой тексель при слое 1024 и 2048, какие меши самые большие. Ничего не меняет. Отчёт в текстовом блоке EC_UV2_report и в буфере обмена"

    def execute(self, context):
        s = settings(context.scene)
        text = format_uv2_stats(uv2_stats(context.scene), (int(s.uv2_res), 2048 if s.uv2_res == "1024" else 1024))
        copied = publish_report("UV2: отчёт", text, UV2_REPORT_TEXT)
        self.report({"INFO"}, text.splitlines()[0] + (" Скопировано в буфер обмена." if copied else ""))
        return {"FINISHED"}


class EC_OT_trim_uvs(bpy.types.Operator):
    bl_idname = "ec.trim_uvs"
    bl_label = "Убрать лишние UV"
    bl_description = "Оставляет у мешей модели только первые две UV-карты (игра использует две)"

    def execute(self, context):
        done = trim_uvs(context.scene)
        self.report({"INFO"}, "Убрано: %s" % ("; ".join(done) if done else "ничего (карт не больше двух)"))
        return {"FINISHED"}


class EC_OT_prepare(bpy.types.Operator):
    bl_idname = "ec.prepare"
    bl_label = "Применить трансформы"
    bl_description = "Кузов: Apply All Transforms. Детали: только Rotation и Scale (Location не применяется, иначе потеряется origin шарнира)"

    def execute(self, context):
        notes = []
        err = prepare_transforms(context.scene, notes)
        if err:
            self.report({"ERROR"}, err)
            return {"CANCELLED"}
        if notes:
            self.report({"WARNING"}, "Трансформы применены, но пропущено %d: %s" % (len(notes), "; ".join(notes[:2])))
            print("\n".join(notes))
        else:
            self.report({"INFO"}, "Трансформы применены")
        return {"FINISHED"}


class EC_OT_static_body(bpy.types.Operator):
    bl_idname = "ec.static_body"
    bl_label = "Склеить статику в body"
    bl_description = ("Выделенные меши (неподвижные части кузова) копируются в коллекцию MODEL в позе текущего кадра "
                      "(трансформы родителей учтены) и склеиваются в один объект body с ролью body и origin в нуле мира. "
                      "Исходные объекты не меняются; повторный запуск заменяет прежний body")

    def execute(self, context):
        scene = context.scene
        meshes = [o for o in context.selected_objects if o.type == "MESH" and o.get("ec_copy") is None]
        if not meshes:
            self.report({"ERROR"}, "Выделите меши неподвижной части кузова")
            return {"CANCELLED"}
        for o in list(bpy.data.objects):
            if o.get("ec_copy") == "body":
                bpy.data.objects.remove(o, do_unlink=True)
        if find_body(scene):
            self.report({"ERROR"}, "В сцене уже есть объект с role = body (не от этого инструмента)")
            return {"CANCELLED"}
        if bpy.data.objects.get("body") is not None:
            self.report({"ERROR"}, "Объект с именем body уже есть: переименуйте его")
            return {"CANCELLED"}
        copies = static_copies(context, meshes, False)
        body = _join(context, copies)
        body.name = "body"
        body.data.name = "body"
        body["role"] = "body"
        body["ec_copy"] = "body"
        s = settings(scene)
        cs = [v.co for v in body.data.vertices]
        lo = [min(p[i] for p in cs) for i in range(3)]
        hi = [max(p[i] for p in cs) for i in range(3)]
        items = [("INFO", "Склеено мешей: %d, треугольников: %d" % (len(meshes), sum(len(p.vertices) - 2 for p in body.data.polygons)), None),
                 ("INFO", "Габарит: ширина (X) %.3f, длина (Y) %.3f, высота (Z) %.3f; Z от %.3f до %.3f" % (hi[0] - lo[0], hi[1] - lo[1], hi[2] - lo[2], lo[2], hi[2]), None)]
        cx, cy = (hi[0] + lo[0]) / 2, (hi[1] + lo[1]) / 2
        if abs(cx) > 0.05 or abs(cy) > 0.05:
            items.append(("WARN", "Центр габарита смещён (X %.3f, Y %.3f): сдвиньте корень исходной модели на (%.3f, %.3f, 0) и склейте заново" % (cx, cy, -cx, -cy), None))
        if abs(lo[2] + s.buffer_h) > 0.1:
            items.append(("INFO", "Низ статики на Z %.3f, головка рельса на Z %.3f: колёса и рама могут быть выше низа" % (lo[2], -s.buffer_h), None))
        text = format_report(items)
        publish_report("Статика в body", text, REPORT_TEXT)
        print(text)
        self.report({"INFO"}, "Создан body в коллекции %s" % MODEL_COLLECTION)
        return {"FINISHED"}


class EC_OT_clean_copy(bpy.types.Operator):
    bl_idname = "ec.clean_copy"
    bl_label = "Чистые копии мешей"
    bl_description = ("Каждый выделенный меш копируется в коллекцию MODEL в позе текущего кадра: без родителей, анимации, поворота и масштаба "
                      "(колёсные пары ставьте на кадр 0). Имя берётся у пустышки-родителя, если меш в ней один")

    def execute(self, context):
        s = settings(context.scene)
        meshes = [o for o in context.selected_objects if o.type == "MESH" and o.get("ec_copy") is None]
        if not meshes:
            self.report({"ERROR"}, "Выделите меши (колёсные пары, рамы тележек)")
            return {"CANCELLED"}
        copies = static_copies(context, meshes, s.copy_center)
        bodies = find_body(context.scene)
        kids = ""
        if len(bodies) == 1:
            for c in copies:
                _adopt(c, bodies[0])
            kids = ", дети body"
        self.report({"INFO"}, "Копий: %d%s (%s)" % (len(copies), kids, ", ".join(o.name for o in copies[:6])))
        return {"FINISHED"}


class EC_OT_make_unit(bpy.types.Operator):
    bl_idname = "ec.make_unit"
    bl_label = "Узел из выделенных колёс"
    bl_description = ("Выделенные колёсные пары (меши, origin в центре оси, детьми body) собираются в узел тележки: создаётся пустышка unit_bogie_<n> "
                      "посередине между крайними осями на высоте оси, колёса становятся её детьми с ролями wheel_<n>_<k> и свойством radius "
                      "(из высоты оси). Если включена галка, активный объект это рама узла (role frame_<n>). Один узел это один радиус колёс")

    def execute(self, context):
        scene = context.scene
        s = settings(scene)
        bodies = find_body(scene)
        if len(bodies) != 1:
            self.report({"ERROR"}, "Нужен ровно один объект с role = body")
            return {"CANCELLED"}
        body = bodies[0]
        sel = [o for o in context.selected_objects if o.type == "MESH" and o is not body]
        frame = None
        act = context.view_layer.objects.active
        if s.unit_frame and act in sel:
            frame = act
            sel.remove(act)
        if not sel:
            self.report({"ERROR"}, "Выделите колёсные пары (меши)")
            return {"CANCELLED"}
        busy = [o.name for o in sel if WHEEL_ROLE_RE.match(role_of(o) or "")]
        if busy:
            self.report({"ERROR"}, "Уже в узле: %s. Уберите роль или удалите узел" % ", ".join(busy[:4]))
            return {"CANCELLED"}
        n = next_unit_number([role_of(o) or "" for o in scene.objects])
        inv_b = body.matrix_world.inverted()
        items = []
        rows = []
        for w in sel:
            rel = inv_b @ w.matrix_world
            a_, b_ = world_bbox(w)
            rows.append((rel.translation.y, rel.translation, (b_[2] - a_[2]) / 2.0, w))
        rows.sort(key=lambda t: t[0])
        rads = []
        for y, loc, half, w in rows:
            r = axle_radius(loc.z, s.buffer_h)
            rads.append(r)
            fl = half - r
            if fl < -0.01 or fl > FLANGE_DEPTH + 0.01:
                items.append(("WARN", "'%s': половина высоты меша %.3f при радиусе %.3f (реборда %.3f, ожидается 0..%.2f): проверьте origin (центр оси) и положение по Z" %
                              (w.name, half, r, fl, FLANGE_DEPTH), None))
            if abs(loc.x) > 0.02:
                items.append(("WARN", "'%s': origin смещён по X на %.3f, пара должна стоять по центру колеи" % (w.name, loc.x), None))
        if max(rads) - min(rads) > 0.01 * max(rads):
            items.append(("WARN", "Колёса разного радиуса (%s): один узел это один радиус, разделите на узлы" % ", ".join("%.3f" % r for r in rads), None))
        r_mean = sum(rads) / len(rads)
        c, offs, _ = unit_layout([t[0] for t in rows])
        z_mean = sum(t[1].z for t in rows) / len(rows)
        unit = bpy.data.objects.new("unit_bogie_%d" % n, None)
        unit.empty_display_type = "PLAIN_AXES"
        unit.empty_display_size = 0.5
        coll = body.users_collection[0] if body.users_collection else scene.collection
        coll.objects.link(unit)
        unit.parent = body
        unit.location = (0.0, c, z_mean)
        unit["role"] = "unit_bogie_%d" % n
        for k, (y, loc, half, w) in enumerate(rows):
            _adopt(w, unit)
            w["role"] = "wheel_%d_%d" % (n, k + 1)
            w["radius"] = round(rads[k], 3)
        if frame is not None:
            _adopt(frame, unit)
            frame["role"] = "frame_%d" % n
        items.insert(0, ("INFO", unit_draft_text(unit.name, unit_draft(c, [t[0] for t in rows], r_mean)), None))
        items.insert(1, ("INFO", "Узел %s: колёс %d, роли wheel_%d_1..wheel_%d_%d, radius по высоте оси%s" %
                         (unit.name, len(rows), n, n, len(rows), ", рама %s" % frame.name if frame is not None else ""), None))
        text = format_report(items)
        publish_report("Узел тележки", text, REPORT_TEXT)
        print(text)
        e, w_, i_ = summarize(items)
        self.report({"WARNING"} if w_ else {"INFO"}, "Узел %s создан. WARN %d" % (unit.name, w_))
        return {"FINISHED"}


class EC_OT_linear_keys(bpy.types.Operator):
    bl_idname = "ec.linear_keys"
    bl_label = "Ключи → Linear"
    bl_description = "Ставит интерполяцию Linear всем ключам действий кузова и его потомков (плавность хода даёт игра)"

    def execute(self, context):
        bodies = find_body(context.scene)
        if len(bodies) != 1:
            self.report({"ERROR"}, "Нужен ровно один объект с role = body")
            return {"CANCELLED"}
        acts = []
        for o in [bodies[0]] + list(bodies[0].children_recursive):
            for a in object_actions(o):
                if a not in acts:
                    acts.append(a)
        lines = []
        for a in acts:
            f0_, k0_, b0_ = linear_stats(a)
            ch = set_linear(a)
            f1_, k1_, b1_ = linear_stats(a)
            lines.append("%s: каналов %d, ключей %d, не Linear было %d, изменено %d, осталось %d" % (a.name, f1_, k1_, b0_, ch, b1_))
        print("\n".join(lines))
        left = sum(1 for l in lines if not l.endswith("осталось 0"))
        self.report({"WARNING"} if left else {"INFO"}, "; ".join(lines[:3]) + ("  [не удалось выставить Linear: пришлите этот текст]" if left else ""))
        return {"FINISHED"}


class EC_OT_parent_body(bpy.types.Operator):
    bl_idname = "ec.parent_body"
    bl_label = "Выделенное: детьми body"
    bl_description = "Делает выделенные объекты потомками body с сохранением положения (как Ctrl+P, Keep Transform, но без ручного выбора родителя)"

    def execute(self, context):
        bodies = find_body(context.scene)
        if len(bodies) != 1:
            self.report({"ERROR"}, "Нужен ровно один объект с role = body")
            return {"CANCELLED"}
        body = bodies[0]
        n = 0
        for o in context.selected_objects:
            if o is body or o.parent is body:
                continue
            _adopt(o, body)
            n += 1
        self.report({"INFO"}, "Детьми body: %d" % n)
        return {"FINISHED"}


class EC_OT_bake_cycle(bpy.types.Operator):
    bl_idname = "ec.bake_cycle"
    bl_label = "Нормализовать привод колеса"
    bl_description = ("Выделите детали привода (шатуны, дышла, парораспределение), последним активным сделайте колесо с анимацией оборота. "
                      "Детали пересоберутся чистыми детьми кузова (в покое без поворота и масштаба), движение запечётся "
                      "в замкнутый цикл mech_<id> на оборот колеса (нужен Blender 4.4+)")

    def execute(self, context):
        s = settings(context.scene)
        bodies = find_body(context.scene)
        if len(bodies) != 1:
            self.report({"ERROR"}, "Нужен ровно один объект с role = body")
            return {"CANCELLED"}
        wheel = context.view_layer.objects.active
        err, items = bake_drive_cycle(context, bodies[0], wheel, list(context.selected_objects), s.cycle_id)
        if err:
            items = [("ERROR", err, None)] + items
        text = format_report(items)
        copied = publish_report("Привод колеса", text, REPORT_TEXT)
        print(text)
        if err:
            self.report({"ERROR"}, err)
            return {"CANCELLED"}
        e, w, i = summarize(items)
        self.report({"WARNING"} if w else {"INFO"}, "Цикл привода готов. WARN %d. %s" % (w, "Отчёт скопирован в буфер обмена" if copied else "Отчёт в тексте EC_report"))
        return {"FINISHED"}


class EC_OT_refs(bpy.types.Operator):
    bl_idname = "ec.refs"
    bl_label = "Эталон: рельсы и колёсные пары"
    bl_description = "Создаёт два рельса-бокса (внутренние грани на расстоянии колеи, верх на Z = -высота буферов) и колёсные пары (два колеса и ось) заданного диаметра; в экспорт не попадают"

    def execute(self, context):
        s = settings(context.scene)
        try:
            ys = [float(v) for v in s.wheel_ys.replace(";", ",").split(",") if v.strip()]
        except ValueError:
            self.report({"ERROR"}, "Колёсные пары по Y: числа через запятую")
            return {"CANCELLED"}
        rails, sets = make_refs(context.scene, s.buffer_h, s.wheel_d, ys, s.gauge)
        self.report({"INFO"}, "Эталон создан: %d рельса и %d колёсных пар (коллекция %s)" % (rails, sets, REF_COLLECTION))
        return {"FINISHED"}


class EC_OT_mech_key(bpy.types.Operator):
    bl_idname = "ec.mech_key"
    bl_label = "Ключ механизма"
    bl_description = "Покой: ключ на кадре 0, действие получает имя mech_<id> и свойство mech_id. Рабочее: ключ на кадре «Кадров хода» + 1 (сначала сдвиньте деталь в рабочее положение)"
    rest: BoolProperty(default=True)

    def execute(self, context):
        obj = context.active_object
        s = settings(context.scene)
        if obj is None or role_of(obj) is None:
            self.report({"ERROR"}, "Выберите деталь с ролью (role)")
            return {"CANCELLED"}
        if not re.match(r"^[a-z][a-z0-9_]*$", s.mech_id):
            self.report({"ERROR"}, "Id механизма: a-z, 0-9, _")
            return {"CANCELLED"}
        if self.rest and mech_id_taken(context.scene, obj, s.mech_id):
            self.report({"ERROR"}, "Id '%s' уже занят объектом '%s' (действие mech_%s). Задайте другой Id: у каждого механизма своё действие" %
                        (s.mech_id, mech_id_taken(context.scene, obj, s.mech_id), s.mech_id))
            return {"CANCELLED"}
        frame = 0 if self.rest else 1 + s.mech_frames
        if mech_key(context.scene, obj, s.mech_id, frame, self.rest) is None:
            self.report({"ERROR"}, "Ключ не создан")
            return {"CANCELLED"}
        if not self.rest:
            context.scene.frame_end = max(context.scene.frame_end, frame)
        self.report({"INFO"}, "Ключ на кадре %d (%s)" % (frame, "покой" if self.rest else "рабочее положение"))
        return {"FINISHED"}


class EC_OT_mech_id_from_action(bpy.types.Operator):
    bl_idname = "ec.mech_id_from_action"
    bl_label = "Взять Id из действия"
    bl_description = "Подставляет в поле «Id механизма» id активного объекта: из имени его действия mech_<id> или из свойства mech_id"

    def execute(self, context):
        mid = object_mech_id(context.active_object)
        if not mid:
            self.report({"WARNING"}, "У активного объекта нет действия mech_<id>")
            return {"CANCELLED"}
        settings(context.scene).mech_id = mid
        self.report({"INFO"}, "Id механизма: %s" % mid)
        return {"FINISHED"}


class EC_OT_ref_planes(bpy.types.Operator):
    bl_idname = "ec.ref_planes"
    bl_label = "Эталон: плоскости"
    bl_description = ("Видимые плоскости с сеткой 1 единица (10 мм модели): синяя на Z=0 (ось буферов, нулевая точка модели), зелёная на Z=-высота буферов "
                      "(головка рельса) и оранжевая на Z=-1.061 (прежняя высота, для моделей до переделки; галка «Старая высота»). Лежат в коллекции EC_ref, "
                      "выбрать мышью нельзя (в Outliner можно включить), в экспорт не входят. Повторное нажатие пересоздаёт их")
    bl_options = {"REGISTER", "UNDO"}

    def execute(self, context):
        s = settings(context.scene)
        k = make_ref_planes(context.scene, s.buffer_h, s.plane_w, s.plane_l, legacy=s.plane_legacy)
        self.report({"INFO"}, "Плоскостей: %d (Z=0, Z=%.3f%s, клетка 1 единица)" % (k, -s.buffer_h, (", Z=%.3f прежняя" % -LEGACY_BUFFER_H) if s.plane_legacy else ""))
        return {"FINISHED"}


class EC_OT_scale_measure(bpy.types.Operator):
    bl_idname = "ec.scale_measure"
    bl_label = "Измерить"
    bl_description = ("Измеряет размер по выбранному источнику, сравнивает с известным размером и записывает нужный множитель в поле «Множитель» "
                      "(его можно поправить руками). Модель не меняет")

    def execute(self, context):
        s = settings(context.scene)
        val, what, err = scale_measure(context, s)
        if err:
            self.report({"ERROR"}, err)
            return {"CANCELLED"}
        try:
            tgt, label = scale_target(s)
            f = scale_factor(val, tgt)
        except ValueError as e:
            self.report({"ERROR"}, "%s: %.4f ед. = %.2f мм модели H0. %s" % (what, val, val * UNIT_MM, e))
            return {"CANCELLED"}
        s.scale_factor = f
        msg = "%s: %.4f ед. = %.2f мм модели H0. Известный размер (%s) %.4f ед. Множитель ×%.5f записан в поле «Множитель»" % (what, val, val * UNIT_MM, label, tgt, f)
        self.report({"INFO"}, msg)
        print(msg)
        return {"FINISHED"}


class EC_OT_scale_apply(bpy.types.Operator):
    bl_idname = "ec.scale_apply"
    bl_label = "Масштабировать модель"
    bl_description = ("Умножает кузов и все его части на число из поля «Множитель» вокруг начала координат (меши, положения, ключи положения, параметры пантографа). "
                      "Z=0 остаётся на оси буферов; эталон EC_ref не трогается. После применения множитель ставится в 1. Отмена: Ctrl+Z")
    bl_options = {"REGISTER", "UNDO"}

    def execute(self, context):
        s = settings(context.scene)
        f = s.scale_factor
        if not 0.05 <= f <= 20.0:
            self.report({"ERROR"}, "Множитель ×%.4f слишком велик или мал: проверьте поле «Множитель»" % f)
            return {"CANCELLED"}
        if abs(f - 1.0) < 1e-5:
            self.report({"INFO"}, "Множитель ×1: ничего не меняю (нажмите «Измерить» или введите число)")
            return {"CANCELLED"}
        n, warns = scale_model(context.scene, f)
        if not n:
            self.report({"ERROR"}, warns[0] if warns else "Нечего масштабировать")
            return {"CANCELLED"}
        s.scale_factor = 1.0
        text = "Модель масштабирована ×%.5f (%d объектов). Положения света и якорей, travel и позиции в паспорте Godot (MechanismConfig, LightConfig) хранятся числами: пересчитайте их.%s" % (
            f, n, (" Предупреждения: " + "; ".join(warns)) if warns else "")
        print(text)
        self.report({"WARNING"} if warns else {"INFO"}, text)
        return {"FINISHED"}


class EC_OT_pantograph_make(bpy.types.Operator):
    bl_idname = "ec.pantograph_make"
    bl_label = "Создать пантограф"
    bl_description = ("Строит простой пантограф по NEM 201/202/301 (H0): основание на изоляторах, рычаги, полоз с контактной вставкой. Детали это дети кузова с ролями "
                      "pantograph_<n>, pantograph_lower_<n>, pantograph_upper_<n>, pantograph_head_<n>, origin в шарнирах, поворот покоя нулевой. "
                      "С галкой «Сразу ключи подъёма» ставит действие mech_pantograph_<n> (Blender 4.4+). Повторный запуск с тем же номером заменяет прежний пантограф")

    def execute(self, context):
        s = settings(context.scene)
        err, items = make_pantograph(context, s)
        if err:
            publish_report("Пантограф", format_report([("ERROR", err, None)]), REPORT_TEXT)
            self.report({"ERROR"}, err)
            return {"CANCELLED"}
        text = format_report(items)
        copied = publish_report("Пантограф", text, REPORT_TEXT)
        print(text)
        e, w, i = summarize(items)
        self.report({"WARNING"} if w else {"INFO"}, "Пантограф %d создан. WARN %d. %s" % (s.pan_n, w, "Отчёт скопирован в буфер обмена" if copied else "Отчёт в тексте EC_report"))
        return {"FINISHED"}


class EC_OT_pantograph_keys(bpy.types.Operator):
    bl_idname = "ec.pantograph_keys"
    bl_label = "Ключи подъёма"
    bl_description = ("Заново ставит ключи пантографа с номером из поля «Номер» по параметрам и положению его основания (сдвинули основание по крыше или потеряли ключи): "
                      "одно действие mech_pantograph_<n> на все подвижные детали, Blender 4.4+")

    def execute(self, context):
        s = settings(context.scene)
        err, items = pan_rekey(context, int(s.pan_n), s.mech_frames)
        if err:
            self.report({"ERROR"}, err)
            return {"CANCELLED"}
        publish_report("Ключи пантографа", format_report(items), REPORT_TEXT)
        self.report({"INFO"}, items[0][1])
        return {"FINISHED"}


class EC_OT_pantograph_remove(bpy.types.Operator):
    bl_idname = "ec.pantograph_remove"
    bl_label = "Удалить пантограф"
    bl_description = "Удаляет все детали пантографа с номером из поля «Номер» (объекты, меши, действие mech_pantograph_<n>)"

    def execute(self, context):
        n = int(settings(context.scene).pan_n)
        k = remove_pantograph(n)
        self.report({"INFO"} if k else {"WARNING"}, "Удалено объектов: %d" % k if k else "Пантографа %d в сцене нет" % n)
        return {"FINISHED"}


class EC_OT_text_to_tex(bpy.types.Operator):
    bl_idname = "ec.text_to_tex"
    bl_label = "Текст в текстуру"
    bl_description = ("Запекает объекты Text (выделенные, с префиксом имени и уже лежащие в коллекции EC_text_src) в один атлас PNG рядом с .glb и один меш Inscriptions "
                      "из квадратов (2 треугольника на надпись, один материал trim_inscriptions, не перекрашивается). Text кладите на поверхность: квадрат прижмётся к кузову "
                      "лучом и поднимется на «Смещение». Исходные Text уходят в коллекцию EC_text_src (в экспорт не идут). Отчёт в панели и в тексте EC_report")

    def execute(self, context):
        s = settings(context.scene)
        texts = collect_texts(context.scene, set(context.selected_objects), s.ins_prefix)
        items = bake_inscriptions(context.scene, texts, s.ins_mm_px, s.ins_offset_mm, inscription_atlas_path(s))
        text = format_report(items)
        copied = publish_report("Текст в текстуру", text, REPORT_TEXT)
        print(text)
        e, w, i = summarize(items)
        self.report({"ERROR"} if e else ({"WARNING"} if w else {"INFO"}),
                    "Текст в текстуру: ERROR %d, WARN %d. %s" % (e, w, "Отчёт скопирован в буфер обмена" if copied else "Отчёт в тексте EC_report"))
        return {"CANCELLED"} if e else {"FINISHED"}


class EC_OT_text_plate(bpy.types.Operator):
    bl_idname = "ec.text_plate"
    bl_label = "Табличку выбранным Text"
    bl_description = ("Записывает табличку (цвет фона и рамки, толщину рамки, поля, скругление из панели) в Custom Properties выделенных объектов Text: "
                      "plate, plate_bg, plate_frame, plate_frame_mm, plate_pad_cm, plate_radius_cm. «Текст в текстуру» нарисует под текстом плашку с рамкой; "
                      "цвет текста берётся из материала Text. Свойства можно править и руками в Object Properties, Custom Properties")

    def execute(self, context):
        s = settings(context.scene)
        texts = [o for o in context.selected_objects if o.type == "FONT"]
        if not texts:
            self.report({"WARNING"}, "Выделите объекты Text")
            return {"CANCELLED"}
        plate = sanitize_plate({"bg": "" if s.plate_nofill else tuple(s.plate_bg), "frame": tuple(s.plate_frame), "frame_mm": s.plate_frame_cm * 10.0,
                                "pad_cm": s.plate_pad_cm, "radius_cm": s.plate_radius_cm})
        for o in texts:
            for k, v in plate_props(plate).items():
                o[k] = v
        self.report({"INFO"}, "Табличка записана в %d Text: фон %s, рамка %s. Нажмите «Текст в текстуру»" % (len(texts), "нет" if plate["bg"] is None else rgb_hex(plate["bg"]), rgb_hex(plate["frame"])))
        return {"FINISHED"}


class EC_OT_text_plate_clear(bpy.types.Operator):
    bl_idname = "ec.text_plate_clear"
    bl_label = "Снять табличку"
    bl_description = "Убирает свойства таблички (plate...) у выделенных объектов Text: при следующем «Текст в текстуру» будет просто текст"

    def execute(self, context):
        texts = [o for o in context.selected_objects if o.type == "FONT"]
        n = 0
        for o in texts:
            had = False
            for k in PLATE_PROP_KEYS:
                if k in o.keys():
                    del o[k]
                    had = True
            n += 1 if had else 0
        self.report({"INFO"}, "Табличка снята у %d Text" % n)
        return {"FINISHED"}


class EC_OT_text_to_mesh(bpy.types.Operator):
    bl_idname = "ec.text_to_mesh"
    bl_label = "Текст в меш"
    bl_description = ("Крупные рельефные буквы: объекты Text (выделенные, с префиксом имени и уже лежащие в коллекции EC_text3d_src) превращаются в один меш Lettering "
                      "с материалом trim_lettering (не перекрашивается) и ограниченным числом треугольников: разрешение кривых, толщина (0: плоский), без фаски и задней грани. "
                      "Мелкие надписи (ниже 20 см) выгоднее «Текст в текстуру». Смещение берётся из блока «Надписи (Text в атлас)». Отчёт в панели и в тексте EC_report")

    def execute(self, context):
        s = settings(context.scene)
        texts = collect_texts(context.scene, set(context.selected_objects), s.txm_prefix, LET_SRC_COLLECTION)
        items = bake_lettering(context.scene, texts, s.txm_res, s.txm_depth_mm, s.ins_offset_mm, s.txm_tri_limit)
        text = format_report(items)
        copied = publish_report("Текст в меш", text, REPORT_TEXT)
        print(text)
        e, w, i = summarize(items)
        self.report({"ERROR"} if e else ({"WARNING"} if w else {"INFO"}),
                    "Текст в меш: ERROR %d, WARN %d. %s" % (e, w, "Отчёт скопирован в буфер обмена" if copied else "Отчёт в тексте EC_report"))
        return {"CANCELLED"} if e else {"FINISHED"}


class EC_OT_prefix_add(bpy.types.Operator):
    bl_idname = "ec.prefix_add"
    bl_label = "Префикс +"
    bl_description = "Добавляет префикс из поля слева в начало имён выделенных объектов (если его там ещё нет). Для эталонов: EC_ref_ исключает объект из проверки «рядом с кузовом»"
    bl_options = {"REGISTER", "UNDO"}

    def execute(self, context):
        pre = settings(context.scene).name_prefix
        if not pre:
            self.report({"WARNING"}, "Поле префикса пустое")
            return {"CANCELLED"}
        n = 0
        for o in context.selected_objects:
            if not o.name.startswith(pre):
                o.name = pre + o.name
                n += 1
        self.report({"INFO"}, "Префикс добавлен: %d" % n)
        return {"FINISHED"}


class EC_OT_prefix_remove(bpy.types.Operator):
    bl_idname = "ec.prefix_remove"
    bl_label = "Префикс -"
    bl_description = "Убирает префикс из поля слева из начала имён выделенных объектов (если он там есть)"
    bl_options = {"REGISTER", "UNDO"}

    def execute(self, context):
        pre = settings(context.scene).name_prefix
        if not pre:
            self.report({"WARNING"}, "Поле префикса пустое")
            return {"CANCELLED"}
        n = 0
        for o in context.selected_objects:
            if o.name.startswith(pre) and len(o.name) > len(pre):
                o.name = o.name[len(pre):]
                n += 1
        self.report({"INFO"}, "Префикс убран: %d" % n)
        return {"FINISHED"}


class EC_OT_export(bpy.types.Operator):
    bl_idname = "ec.export"
    bl_label = "Экспорт .glb"
    bl_description = "Проверка, экспорт кузова с потомками и проверка готового файла (glb_preflight). Отчёт в панели, буфере обмена и тексте EC_preflight"

    def execute(self, context):
        s = settings(context.scene)
        path = default_export_path(s)
        ok, msg, rep = do_export(context.scene, path, s.kind, s.buffer_h, s.brush)
        copied = publish_report("Экспорт: " + msg, (msg + "\n\n" + rep) if rep else msg, PREFLIGHT_TEXT)
        print(msg)
        print(rep)
        self.report({"INFO"} if ok else {"ERROR"}, msg + (". Отчёт скопирован в буфер обмена" if copied else ""))
        return {"FINISHED"} if ok else {"CANCELLED"}


class EC_PT_panel(bpy.types.Panel):
    bl_label = "EC: модель для игры"
    bl_idname = "EC_PT_panel"
    bl_space_type = "VIEW_3D"
    bl_region_type = "UI"
    bl_category = "EC"

    def draw(self, context):
        lay = self.layout
        s = settings(context.scene)
        col = lay.column(align=True)
        col.prop(s, "kind")
        col.prop(s, "buffer_h")
        col.prop(s, "brush")


class _ECSub(bpy.types.Panel):
    """База блоков панели EC: сворачиваются щелчком по заголовку. Подпанели рисуются после главной, поэтому экспорт и отчёт тоже блоки (порядок как раньше)"""
    bl_space_type = "VIEW_3D"
    bl_region_type = "UI"
    bl_category = "EC"
    bl_parent_id = "EC_PT_panel"


class EC_PT_roles(_ECSub):
    bl_label = "1. Роли и трансформы"
    bl_idname = "EC_PT_roles"

    def draw(self, context):
        box = self.layout
        s = settings(context.scene)
        box.operator("ec.prepare", icon="OBJECT_ORIGIN")
        box.separator()
        box.prop(s, "role_preset", text="")
        op = box.operator("ec.set_role", text="Назначить из шаблона")
        op.use_preset = True
        box.prop(s, "role")
        op = box.operator("ec.set_role", text="Назначить свою")
        op.use_preset = False
        box.operator("ec.clear_role", icon="X")
        box.operator("ec.add_buffers", icon="EMPTY_AXIS")


class EC_PT_prep(_ECSub):
    bl_label = "2. Подготовка"
    bl_idname = "EC_PT_prep"

    def draw(self, context):
        box = self.layout
        s = settings(context.scene)
        row = box.row(align=True)
        row.operator("ec.make_uvs", icon="UV")
        row.operator("ec.trim_uvs", icon="TRASH")
        row = box.row(align=True)
        row.prop(s, "uv2_rebuild")
        row.operator("ec.remove_uv2", icon="X")
        row = box.row(align=True)
        row.prop(s, "uv2_weight_value", text="")
        row.operator("ec.add_uv2_weight", icon="ADD")
        box.operator("ec.pack_uv2", icon="UV")
        row = box.row(align=True)
        row.prop(s, "uv2_res", text="")
        row.prop(s, "uv2_margin_px")
        box.operator("ec.uv2_report", icon="INFO")
        col = box.column(align=True)
        col.prop(s, "wheel_d")
        col.prop(s, "gauge")
        col.prop(s, "wheel_ys")
        box.operator("ec.refs", icon="MESH_CYLINDER")
        row = box.row(align=True)
        row.prop(s, "plane_w", text="Ширина")
        row.prop(s, "plane_l", text="Длина")
        box.prop(s, "plane_legacy")
        box.operator("ec.ref_planes", icon="MESH_GRID")
        row = box.row(align=True)
        row.prop(s, "name_prefix", text="")
        row.operator("ec.prefix_add", text="Префикс +")
        row.operator("ec.prefix_remove", text="Префикс -")


class EC_PT_scale(_ECSub):
    bl_label = "2в. Масштаб модели"
    bl_idname = "EC_PT_scale"

    def draw(self, context):
        box = self.layout
        s = settings(context.scene)
        col = box.column(align=True)
        col.prop(s, "scale_src")
        col.prop(s, "scale_preset")
        if s.scale_preset == "CUSTOM":
            col.prop(s, "scale_value")
        box.operator("ec.scale_measure", icon="DRIVER_DISTANCE")
        box.prop(s, "scale_factor")
        box.operator("ec.scale_apply", icon="FULLSCREEN_ENTER")


class EC_PT_text(_ECSub):
    bl_label = "2б. Надписи (Text в атлас)"
    bl_idname = "EC_PT_text"

    def draw(self, context):
        box = self.layout
        s = settings(context.scene)
        col = box.column(align=True)
        col.prop(s, "ins_mm_px")
        col.prop(s, "ins_offset_mm")
        col.prop(s, "ins_prefix")
        box.operator("ec.text_to_tex", icon="FONT_DATA")
        pb = box.box()
        pb.label(text="Табличка для выделенных Text")
        pcol = pb.column(align=True)
        pcol.prop(s, "plate_nofill")
        row_bg = pcol.row()
        row_bg.enabled = not s.plate_nofill
        row_bg.prop(s, "plate_bg")
        pcol.prop(s, "plate_frame")
        pcol.prop(s, "plate_frame_cm")
        pcol.prop(s, "plate_pad_cm")
        pcol.prop(s, "plate_radius_cm")
        prow = pb.row(align=True)
        prow.operator("ec.text_plate", icon="MESH_PLANE")
        prow.operator("ec.text_plate_clear", icon="X")
        box.separator()
        box.label(text="Text в меш (крупные рельефные буквы)")
        col = box.column(align=True)
        col.prop(s, "txm_res")
        col.prop(s, "txm_depth_mm")
        col.prop(s, "txm_tri_limit")
        col.prop(s, "txm_prefix")
        box.operator("ec.text_to_mesh", icon="MESH_DATA")


class EC_PT_mech(_ECSub):
    bl_label = "3. Механизм (анимация)"
    bl_idname = "EC_PT_mech"

    def draw(self, context):
        box = self.layout
        s = settings(context.scene)
        ao = context.active_object
        if ao is None:
            box.label(text="Активный объект: нет", icon="OBJECT_DATA")
        else:
            cur = object_mech_id(ao)
            box.label(text="Активный: %s (роль %s)" % (ao.name, role_of(ao) or "нет"), icon="OBJECT_DATA")
            acts = [a.name for a in object_actions(ao)]
            box.label(text="Действие: %s" % (", ".join(acts) if acts else "нет"), icon="ACTION")
            if cur:
                box.label(text="Id механизма объекта: %s" % cur, icon="CHECKMARK")
        row = box.row(align=True)
        row.prop(s, "mech_id")
        row.operator("ec.mech_id_from_action", text="", icon="EYEDROPPER")
        box.prop(s, "mech_frames")
        row = box.row(align=True)
        op = row.operator("ec.mech_key", text="Ключ: покой")
        op.rest = True
        op = row.operator("ec.mech_key", text="Ключ: рабочее")
        op.rest = False
        box.separator()
        box.label(text="Из чужой модели (Sketchfab и т. п.)")
        box.operator("ec.static_body", icon="MESH_DATA")
        row = box.row(align=True)
        row.operator("ec.clean_copy", icon="DUPLICATE")
        row.prop(s, "copy_center", text="", icon="PIVOT_BOUNDBOX")
        box.operator("ec.parent_body", icon="OUTLINER_OB_GROUP_INSTANCE")
        box.separator()
        box.label(text="Узлы тележек (колёса и рамы)")
        box.prop(s, "unit_frame")
        box.operator("ec.make_unit", icon="EMPTY_AXIS")
        box.separator()
        box.label(text="Привод колеса (цикл на оборот)")
        box.prop(s, "cycle_id")
        box.operator("ec.bake_cycle", icon="ACTION")
        box.operator("ec.linear_keys", icon="IPO_LINEAR")


class EC_PT_pantograph(_ECSub):
    bl_label = "3б. Пантограф (процедурный)"
    bl_idname = "EC_PT_pantograph"

    def draw(self, context):
        box = self.layout
        s = settings(context.scene)
        col = box.column(align=True)
        col.prop(s, "pan_kind")
        col.prop(s, "pan_system")
        col.prop(s, "pan_n")
        col.prop(s, "pan_y0")
        col.prop(s, "pan_roof_z")
        col.prop(s, "pan_base_h")
        if s.pan_kind == "SINGLE":
            col.prop(s, "pan_knee")
        col.prop(s, "pan_work_rail")
        col.prop(s, "pan_a_work")
        col.prop(s, "pan_arm_len")
        col.prop(s, "mech_frames")
        box.prop(s, "pan_keys")
        box.operator("ec.pantograph_make", icon="MOD_SOLIDIFY")
        row = box.row(align=True)
        row.operator("ec.pantograph_keys", icon="ACTION")
        row.operator("ec.pantograph_remove", icon="X")


class EC_PT_export(_ECSub):
    bl_label = "4. Экспорт"
    bl_idname = "EC_PT_export"

    def draw(self, context):
        box = self.layout
        s = settings(context.scene)
        box.prop(s, "models_dir")
        box.operator("ec.export", icon="EXPORT")


class EC_PT_check(_ECSub):
    bl_label = "Проверка модели"
    bl_idname = "EC_PT_check"

    def draw(self, context):
        self.layout.operator("ec.check", icon="CHECKMARK")


class EC_PT_report(_ECSub):
    bl_label = "Последний отчёт"
    bl_idname = "EC_PT_report"

    @classmethod
    def poll(cls, context):
        return bool(LAST["text"])

    def draw_header(self, context):
        self.layout.label(text="", icon="TEXT")

    def draw(self, context):
        box = self.layout
        s = settings(context.scene)
        box.label(text=LAST["title"] or "Последний отчёт")
        row = box.row(align=True)
        row.operator("ec.show_report", text="Показать", icon="TEXT")
        row.operator("ec.copy_report", text="Копировать", icon="COPYDOWN")
        row.operator("ec.open_report", text="В Text", icon="WINDOW")
        col = box.column(align=True)
        col.prop(s, "wrap")
        col.prop(s, "show_info")
        order = {"ERROR": 0, "WARN": 1, "INFO": 2, "SUMMARY": 3}
        for lv, tx in sorted(LAST["lines"], key=lambda x: order[x[0]]):
            if lv == "INFO" and not s.show_info:
                continue
            draw_wrapped(box, lv, tx, s.wrap)


CLASSES = (ECSettings, EC_OT_check, EC_OT_show_report, EC_OT_copy_report, EC_OT_open_report, EC_OT_set_role, EC_OT_clear_role, EC_OT_add_buffers,
           EC_OT_prepare, EC_OT_static_body, EC_OT_clean_copy, EC_OT_parent_body, EC_OT_make_unit, EC_OT_linear_keys, EC_OT_bake_cycle, EC_OT_make_uvs, EC_OT_remove_uv2, EC_OT_add_uv2_weight, EC_OT_pack_uv2, EC_OT_uv2_report, EC_OT_trim_uvs, EC_OT_refs, EC_OT_text_to_tex, EC_OT_text_plate, EC_OT_text_plate_clear, EC_OT_text_to_mesh, EC_OT_ref_planes, EC_OT_scale_measure, EC_OT_scale_apply, EC_OT_mech_key, EC_OT_mech_id_from_action, EC_OT_pantograph_make, EC_OT_pantograph_keys, EC_OT_pantograph_remove, EC_OT_prefix_add, EC_OT_prefix_remove, EC_OT_export,
           EC_PT_panel, EC_PT_roles, EC_PT_prep, EC_PT_scale, EC_PT_text, EC_PT_mech, EC_PT_pantograph, EC_PT_export, EC_PT_check, EC_PT_report)


def register():
    for c in CLASSES:
        bpy.utils.register_class(c)
    bpy.types.Scene.ec_tools = PointerProperty(type=ECSettings)
    if _load_post not in bpy.app.handlers.load_post:
        bpy.app.handlers.load_post.append(_load_post)
    subscribe_active_object()


def unregister():
    try:
        bpy.msgbus.clear_by_owner(_MSGBUS_OWNER)
    except Exception:
        pass
    if _load_post in bpy.app.handlers.load_post:
        bpy.app.handlers.load_post.remove(_load_post)
    del bpy.types.Scene.ec_tools
    for c in reversed(CLASSES):
        bpy.utils.unregister_class(c)


# ---------------------------------------------------------------- командная строка

def _cli(argv):
    import argparse
    ap = argparse.ArgumentParser(prog="ec_model_tools")
    ap.add_argument("cmd", choices=["check", "export"])
    ap.add_argument("--id", default="")
    ap.add_argument("--kind", choices=["trains", "buildings"], default="trains")
    ap.add_argument("--buffer-h", type=float, default=BUFFER_H)
    ap.add_argument("--brush", action="store_true")
    ap.add_argument("--models-dir", default=DEFAULT_MODELS_DIR, help="папка моделей игры (по умолчанию %s)" % DEFAULT_MODELS_DIR)
    ap.add_argument("--out", default="", help="путь .glb (по умолчанию <папка моделей>/<id>/<id>.glb)")
    a = ap.parse_args(argv)
    scene = bpy.context.scene
    if a.cmd == "check":
        items = check_model(scene, a.buffer_h, a.kind, a.brush)
        print(format_report(items))
        return 1 if any(lv == "ERROR" for lv, _, _ in items) else 0
    path = a.out
    if not path:
        class _S:  # минимальная замена настроек панели; id по умолчанию берётся из имени файла .blend
            model_id, kind, models_dir = a.id, a.kind, a.models_dir
        path = default_export_path(_S)
    ok, msg, rep = do_export(scene, path, a.kind, a.buffer_h, a.brush)
    print(msg)
    print(rep)
    return 0 if ok else 1


if __name__ == "__main__":
    if "--" in sys.argv and bpy.app.background:
        sys.exit(_cli(sys.argv[sys.argv.index("--") + 1:]))
    register()
