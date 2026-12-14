#!/usr/bin/env python3
"""Проверка надписей на моделях (ATTN_22 I5 «Текст в текстуру» и I6 «Текст в меш»):  python tools/test_inscription_bake.py

1. Чистые функции tools/blender/ec_model_tools.py без Blender (модуль bpy подменён заглушкой): размеры, укладка в атлас, UV, сборка атласа,
   PNG, цвет, выбор Text, прижим луча, отчёт об ошибках.
2. tools/glb_preflight.py на .glb, собранном из data/models/wagon_coal_01 с добавленным мешем надписей: материал, альфа-режим, атлас,
   квадраты, и что меш надписей не считается «мешем без UV2».
3. I6: удаление задних граней и сдвиг, счёт треугольников, отчёт об ошибках; preflight на меше объёмных надписей (порог треугольников, без UV).
4. I8c: табличка в атласе: разбор цветов и свойств, границы, плашка с рамкой и скруглением, текст поверх, сборка атласа с цветом по пикселям.
Рендер Workbench, преобразование Text в меш, материалы и экспорт проверяются в Blender (см. ATTN_22 I5, I6 и I8, проверка в Blender).
"""
import importlib.util
import json
import math
import os
import random
import struct
import subprocess
import sys
import tempfile
import types
import zlib

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
SRC = os.path.join(ROOT, "data", "models", "wagon_coal_01", "wagon_coal_01.glb")
PREFLIGHT = os.path.join(HERE, "glb_preflight.py")
fails = []


def check(label, ok, extra=""):
    print(("PASS " if ok else "FAIL ") + label + ("" if ok else "  " + str(extra)))
    if not ok:
        fails.append(label)


# ---------------------------------------------------------------- 1. функции Blender-скрипта с заглушкой bpy

class Anything:
    def __call__(self, *a, **k):
        return Anything()

    def __getattr__(self, name):
        return Anything()


def stub_bpy():
    bpy = types.ModuleType("bpy")
    bpy.types = types.SimpleNamespace(PropertyGroup=object, Operator=object, Panel=object, UIList=object, Scene=Anything())
    bpy.props = types.ModuleType("bpy.props")
    for n in ("BoolProperty", "EnumProperty", "FloatProperty", "FloatVectorProperty", "IntProperty", "PointerProperty", "StringProperty"):
        setattr(bpy.props, n, lambda *a, **k: None)
    bpy.app = Anything()
    bpy.context = Anything()
    bpy.data = Anything()
    bpy.ops = Anything()
    sys.modules["bpy"] = bpy
    sys.modules["bpy.props"] = bpy.props
    for n in ("mathutils", "bmesh"):
        sys.modules.setdefault(n, Anything())


stub_bpy()
spec = importlib.util.spec_from_file_location("ec_model_tools", os.path.join(HERE, "blender", "ec_model_tools.py"))
mod = importlib.util.module_from_spec(spec)
try:
    spec.loader.exec_module(mod)
    loaded = True
except Exception as e:  # noqa: BLE001
    loaded = False
    print("импорт не удался:", e)
check("ec_model_tools импортируется с заглушкой bpy", loaded)


class V:
    """Минимальный трёхмерный вектор для текста прижима"""
    def __init__(self, x, y, z):
        self.t = (float(x), float(y), float(z))

    def __add__(self, o):
        return V(*(a + b for a, b in zip(self.t, o.t)))

    def __sub__(self, o):
        return V(*(a - b for a, b in zip(self.t, o.t)))

    def __mul__(self, k):
        return V(*(a * k for a in self.t))

    def __neg__(self):
        return V(*(-a for a in self.t))

    def dot(self, o):
        return sum(a * b for a, b in zip(self.t, o.t))

    def __getitem__(self, i):
        return self.t[i]


class Obj:
    def __init__(self, name, typ="FONT", cols=(), color=(1.0, 1.0, 1.0, 1.0), slots=()):
        self.name, self.type, self.color, self.material_slots = name, typ, color, list(slots)
        self.users_collection = [types.SimpleNamespace(name=c) for c in cols]
        self.props = {}

    def get(self, k, d=None):
        return self.props.get(k, d)


if loaded:
    # ---- размеры
    check("next_pow2", [mod.next_pow2(n) for n in (1, 2, 3, 100, 1024, 1025)] == [1, 2, 4, 128, 1024, 2048])
    check("quad_px: 83 см при 5 мм/px = 166 px плюс поле по 1 px", mod.quad_px(0.83, 5.0) == 168, mod.quad_px(0.83, 5.0))
    check("quad_px: крошечный габарит не меньше 4 px плюс поле", mod.quad_px(0.0001, 5.0) == 6)
    check("quad_px: круглое число не округляется вверх лишний раз (0.1 м при 5 мм = 20 px)", mod.quad_px(0.1, 5.0) == 22)

    # ---- укладка
    check("pack_rects: пусто", mod.pack_rects([]) == ([], 0, 0))
    one = mod.pack_rects([(100, 40)])
    check("pack_rects: одна надпись в углу, стороны степени двойки", one == ([(0, 0)], 128, 64), one)
    check("pack_rects: шире предела не влезает", mod.pack_rects([(2049, 10)]) is None)
    check("pack_rects: по площади не влезает", mod.pack_rects([(2000, 1500), (2000, 1500)]) is None)
    rnd = random.Random(7)
    ok_all, bad = True, None
    for trial in range(40):
        sizes = [(rnd.randint(20, 400), rnd.randint(16, 120)) for _ in range(rnd.randint(1, 14))]
        res = mod.pack_rects(sizes)
        if res is None:
            continue
        pos, W, H = res
        pw = W & (W - 1) == 0 and H & (H - 1) == 0 and W <= 2048 and H <= 2048
        inside = all(x >= 0 and y >= 0 and x + w <= W and y + h <= H for (x, y), (w, h) in zip(pos, sizes))
        overlap = any(pos[i][0] < pos[j][0] + sizes[j][0] and pos[j][0] < pos[i][0] + sizes[i][0] and
                      pos[i][1] < pos[j][1] + sizes[j][1] and pos[j][1] < pos[i][1] + sizes[i][1]
                      for i in range(len(sizes)) for j in range(i + 1, len(sizes)))
        if not (pw and inside and not overlap):
            ok_all, bad = False, (sizes, res)
            break
    check("pack_rects: 40 случайных наборов: степени двойки, в границах листа, без пересечений", ok_all, bad)
    two = mod.pack_rects([(1000, 50), (1000, 50)])
    check("pack_rects: два длинных ряда складываются в 1024 x 128, а не 2048 x 64", two is not None and (two[1], two[2]) == (1024, 128), two)

    # ---- UV
    u0, v0, u1, v1 = mod.uv_rect(8, 16, 100, 40, 256, 128, 8)
    check("uv_rect: внутренняя часть без поля, v от низа", (u0, v0, u1, v1) == (16 / 256, 24 / 128, 116 / 256, 64 / 128), (u0, v0, u1, v1))

    # ---- цвет
    check("linear_to_srgb: 0, 1, 0.5 линейный даёт 0.735", mod.linear_to_srgb(0) == 0 and abs(mod.linear_to_srgb(1) - 1) < 1e-9 and abs(mod.linear_to_srgb(0.5) - 0.7354) < 1e-3)
    mat = types.SimpleNamespace(node_tree=types.SimpleNamespace(nodes=[
        types.SimpleNamespace(type="BSDF_PRINCIPLED", inputs={"Base Color": types.SimpleNamespace(is_linked=False, default_value=(1.0, 0.0, 0.5, 1.0))})]),
        diffuse_color=(0, 0, 0, 1))
    mat.node_tree.nodes[0].inputs = type("D", (dict,), {})(mat.node_tree.nodes[0].inputs)
    col = mod.text_color(Obj("t", slots=[types.SimpleNamespace(material=mat)]))
    check("text_color: Base Color материала, линейный в sRGB", abs(col[0] - 1.0) < 1e-9 and col[1] == 0.0 and abs(col[2] - 0.7354) < 1e-3, col)
    col2 = mod.text_color(Obj("t", color=(0.0, 1.0, 0.0, 1.0)))
    check("text_color: без материала цвет объекта", col2[0] == 0.0 and abs(col2[1] - 1.0) < 1e-9 and col2[2] == 0.0, col2)

    # ---- атлас и PNG
    import numpy as np
    a1 = np.zeros((4, 6), dtype=np.float32)
    a1[1, 2] = 1.0
    a1[2, 3] = 0.5
    a2 = np.ones((2, 2), dtype=np.float32)
    g = 2
    sizes = [(6 + 2 * g, 4 + 2 * g), (2 + 2 * g, 2 + 2 * g)]
    pos, W, H = mod.pack_rects(sizes)
    atlas = mod.compose_atlas([{"alpha": a1, "color": (1.0, 0.0, 0.0)}, {"alpha": a2, "color": (0.0, 0.0, 1.0)}], pos, W, H, g)
    x, y = pos[0]
    check("compose_atlas: форма и тип", atlas.shape == (H, W, 4) and atlas.dtype == np.uint8)
    check("compose_atlas: альфа буквы на своём месте, полупрозрачная 128", atlas[y + g + 1, x + g + 2, 3] == 255 and atlas[y + g + 2, x + g + 3, 3] == 128, (atlas[y + g + 1, x + g + 2, 3], atlas[y + g + 2, x + g + 3, 3]))
    check("compose_atlas: поле прозрачное, но цвет надписи продлён (мипы без тёмной каймы)",
          atlas[y, x, 3] == 0 and tuple(atlas[y, x, :3]) == (255, 0, 0) and tuple(atlas[y + g + 3, x + g + 5, :3]) == (255, 0, 0))
    x2, y2 = pos[1]
    check("compose_atlas: вторая надпись своим цветом, чужой цвет не затёрт", tuple(atlas[y2 + g, x2 + g, :3]) == (0, 0, 255) and atlas[y2 + g, x2 + g, 3] == 255 and tuple(atlas[y, x, :3]) == (255, 0, 0))
    # PNG: разбор обратно
    data = mod.png_bytes(atlas)
    sig_ok = data[:8] == b"\x89PNG\r\n\x1a\n"
    pos_i, idat, ihdr = 8, b"", None
    while pos_i < len(data):
        ln = struct.unpack(">I", data[pos_i:pos_i + 4])[0]
        tag = data[pos_i + 4:pos_i + 8]
        body = data[pos_i + 8:pos_i + 8 + ln]
        crc = struct.unpack(">I", data[pos_i + 8 + ln:pos_i + 12 + ln])[0]
        if crc != (zlib.crc32(tag + body) & 0xFFFFFFFF):
            sig_ok = False
        if tag == b"IHDR":
            ihdr = struct.unpack(">IIBBBBB", body)
        elif tag == b"IDAT":
            idat += body
        pos_i += 12 + ln
    raw = zlib.decompress(idat)
    rows = [raw[k * (1 + W * 4) + 1:(k + 1) * (1 + W * 4)] for k in range(H)]
    check("png_bytes: сигнатура, CRC, IHDR RGBA 8 бит нужного размера", sig_ok and ihdr == (W, H, 8, 6, 0, 0, 0), ihdr)
    check("png_bytes: строка 0 файла это верх (атлас хранится снизу вверх)", rows[0] == atlas[H - 1].tobytes() and rows[H - 1] == atlas[0].tobytes())
    check("atlas_memory_kb: 1024 x 512 RGBA с мипами около 2731 КБ", abs(mod.atlas_memory_kb(1024, 512) - 2730.7) < 1)

    # ---- выбор Text
    scene = types.SimpleNamespace(objects=[Obj("ins_a"), Obj("ins_b", cols=["EC_text_src"]), Obj("other"), Obj("INS_c"), Obj("Cube", typ="MESH"), Obj("sel")])
    got = [o.name for o in mod.collect_texts(scene, {scene.objects[5]}, "ins_")]
    check("collect_texts: выделенные, префикс без учёта регистра, коллекция исходников; меши и чужие нет, по имени",
          got == ["INS_c", "ins_a", "ins_b", "sel"], got)
    got2 = [o.name for o in mod.collect_texts(scene, set(), "")]
    check("collect_texts: пустой префикс не берёт всё подряд", got2 == ["ins_b"], got2)

    # ---- прижим луча
    class Bvh:
        """Плоскость высотой h над плоскостью надписи; опционально 'провал' (нет попадания) у края"""
        def __init__(self, h, miss_edge=False, far=False):
            self.h, self.miss_edge, self.far = h, miss_edge, far

        def ray_cast(self, origin, direction, dist):
            if self.miss_edge and abs(origin[0]) > 0.3:
                return (None, None, None, None)
            hh = 0.5 if self.far else self.h
            return (V(origin[0], origin[1], hh), V(0, 0, 1), 0, 0.0)

    c, u, v, n = V(0, 0, 0), V(1, 0, 0), V(0, 1, 0), V(0, 0, 1)
    check("text_lift: плоская поверхность на 4 мм выше плоскости", abs(mod.text_lift(Bvh(0.004), c, u, v, n, 0.8, 0.1) - 0.004) < 1e-9)
    check("text_lift: поверхность ниже плоскости даёт отрицательное значение", abs(mod.text_lift(Bvh(-0.01), c, u, v, n, 0.8, 0.1) + 0.01) < 1e-9)
    check("text_lift: попадания у центра хватает, когда у краёв луч промахнулся", abs(mod.text_lift(Bvh(0.002, miss_edge=True), c, u, v, n, 0.8, 0.1) - 0.002) < 1e-9)
    check("text_lift: чужая геометрия дальше 10 см не считается, значит нет попаданий", mod.text_lift(Bvh(0, far=True), c, u, v, n, 0.8, 0.1) is None)

    # ---- отчёт об ошибках, до Blender-вызовов
    mod.find_body = lambda sc: []
    items = mod.bake_inscriptions(None, [Obj("t")], 5.0, 3.0, "x.png")
    check("bake_inscriptions: нет кузова: ERROR про role = body", len(items) == 1 and items[0][0] == "ERROR" and "role = body" in items[0][1], items)
    mod.find_body = lambda sc: [Obj("body", "MESH")]
    items = mod.bake_inscriptions(None, [], 5.0, 3.0, "x.png")
    check("bake_inscriptions: нет Text: ERROR с подсказкой про префикс", len(items) == 1 and items[0][0] == "ERROR" and "префикс" in items[0][1].lower(), items)
    check("формат отчёта: число полей и итог", mod.format_report([("ERROR", "e", None), ("INFO", "i", None)]).endswith("Итог: ERROR 1, WARN 0, INFO 1"))


# ---------------------------------------------------------------- 2. glb_preflight на сборном .glb

def load(path):
    d = open(path, "rb").read()
    jl = struct.unpack("<I", d[12:16])[0]
    j = json.loads(d[20:20 + jl])
    off = 20 + jl
    bl = struct.unpack("<I", d[off:off + 4])[0]
    return j, d[off + 8:off + 8 + bl]


def save(path, j, binb):
    js = json.dumps(j, separators=(",", ":")).encode("utf-8")
    js += b" " * ((4 - len(js) % 4) % 4)
    binb += b"\0" * ((4 - len(binb) % 4) % 4)
    total = 12 + 8 + len(js) + 8 + len(binb)
    with open(path, "wb") as f:
        f.write(struct.pack("<4sII", b"glTF", 2, total))
        f.write(struct.pack("<I4s", len(js), b"JSON") + js)
        f.write(struct.pack("<I4s", len(binb), b"BIN\0") + binb)


def add_view(j, binb, data):
    start = len(binb)
    binb += data
    binb += b"\0" * ((4 - len(binb) % 4) % 4)
    j["bufferViews"].append({"buffer": 0, "byteOffset": start, "byteLength": len(data)})
    j["buffers"][0]["byteLength"] = len(binb)
    return len(j["bufferViews"]) - 1, binb


def add_acc(j, binb, data, comp, typ, count, mm=None):
    bv, binb = add_view(j, binb, data)
    acc = {"bufferView": bv, "componentType": comp, "count": count, "type": typ}
    if mm:
        acc["min"], acc["max"] = mm
    j["accessors"].append(acc)
    return len(j["accessors"]) - 1, binb


LAST_GLB = [""]


def build(quads=2, alpha="MASK", texture=True, atlas=(256, 128), bad_quads=False, name="trim_inscriptions", uv=True, files=None):
    j, binb = load(SRC)
    nodes = j["nodes"]
    body = next(i for i, n in enumerate(nodes) if (n.get("extras") or {}).get("role") == "body")
    verts, uv_c, idx = [], [], []
    for q in range(quads):
        x0 = -0.5 + q * 0.6
        base = len(verts)
        verts += [(x0, 0.0, 1.0), (x0 + 0.5, 0.0, 1.0), (x0 + 0.5, 0.0, 1.1), (x0, 0.0, 1.1)]
        uv_c += [(0, 0), (1, 0), (1, 1), (0, 1)]
        idx += [base, base + 1, base + 2, base, base + 2, base + 3]
    if bad_quads:
        idx = idx[:-3]
    flat = [c for v in verts for c in v]
    lo = [min(v[k] for v in verts) for k in range(3)]
    hi = [max(v[k] for v in verts) for k in range(3)]
    a_pos, binb = add_acc(j, binb, struct.pack("<%df" % len(flat), *flat), 5126, "VEC3", len(verts), (lo, hi))
    a_nor, binb = add_acc(j, binb, struct.pack("<%df" % (3 * len(verts)), *([0.0, -1.0, 0.0] * len(verts))), 5126, "VEC3", len(verts))
    a_uv, binb = add_acc(j, binb, struct.pack("<%df" % (2 * len(uv_c)), *[c for p in uv_c for c in p]), 5126, "VEC2", len(uv_c))
    a_idx, binb = add_acc(j, binb, struct.pack("<%dH" % len(idx), *idx), 5123, "SCALAR", len(idx))
    mat = {"name": name, "pbrMetallicRoughness": {"baseColorFactor": [1, 1, 1, 1], "metallicFactor": 0.0, "roughnessFactor": 0.8}}
    if alpha != "OPAQUE":
        mat["alphaMode"] = alpha
    if texture and name == "trim_inscriptions":
        import numpy as np
        png = mod.png_bytes(np.zeros((atlas[1], atlas[0], 4), dtype=np.uint8))
        bv, binb = add_view(j, binb, png)
        j.setdefault("images", []).append({"bufferView": bv, "mimeType": "image/png", "name": "atlas"})
        j.setdefault("textures", []).append({"source": len(j["images"]) - 1})
        mat["pbrMetallicRoughness"]["baseColorTexture"] = {"index": len(j["textures"]) - 1}
    j["materials"].append(mat)
    attrs = {"POSITION": a_pos, "NORMAL": a_nor}
    if uv:
        attrs["TEXCOORD_0"] = a_uv
    j["meshes"].append({"name": "Inscriptions", "primitives": [{"attributes": attrs,
                                                                "indices": a_idx, "material": len(j["materials"]) - 1}]})
    nodes.append({"name": "Inscriptions", "mesh": len(j["meshes"]) - 1})
    nodes[body].setdefault("children", []).append(len(nodes) - 1)
    out = os.path.join(tempfile.mkdtemp(), "t.glb")
    save(out, j, binb)
    LAST_GLB[0] = out
    for fname, content in (files or {}).items():       # соседние файлы модели: .glb.import, вынесенные Godot картинки
        with open(os.path.join(os.path.dirname(out), fname), "w", encoding="utf-8", newline="") as f:
            f.write(content)
    r = subprocess.run([sys.executable, PREFLIGHT, out, "--brush"], capture_output=True)
    return (r.stdout + r.stderr).decode("utf-8", "replace")


def lines(txt, key):
    return [ln for ln in txt.split("\n") if key in ln]


if loaded:
    base = subprocess.run([sys.executable, PREFLIGHT, SRC, "--brush"], capture_output=True).stdout.decode("utf-8", "replace")
    good = build()
    check("надписи: исправный файл, preflight не падает", "Итог:" in good, good[-300:])
    check("надписи: строка итога (2 квадрата, 4 треугольника, атлас 256 x 128)", len(lines(good, "Надписи: 2 квадратов, 4 треугольников, атлас 256 x 128")) == 1, lines(good, "Надписи"))
    check("надписи: нет ERROR и WARN про материал, атлас, квадраты, прозрачность",
          not [ln for ln in lines(good, "[ERROR]") + lines(good, "[WARN]") if any(k in ln for k in ("надпис", "Надпис", "trim_inscriptions", "прозрачн"))],
          lines(good, "[WARN]") + lines(good, "[ERROR]"))
    check("надписи: меш без UV2 не считается «мешем без UV2» (кисть остаётся доступной)",
          not lines(good, "UV2 (TEXCOORD_1) нет у") and len(lines(good, "Атлас UV2 для кисти")) == 1
          and lines(good, "Атлас UV2 для кисти")[0].split("в общем листе")[1].split("мешей")[0] == lines(base, "Атлас UV2 для кисти")[0].split("в общем листе")[1].split("мешей")[0],
          (lines(good, "UV2"), lines(base, "Атлас UV2")))
    check("надписи: «прозрачный материал не glass_/emit_» для trim_inscriptions не выдаётся", not lines(good, "прозрачный"))
    check("надписи: материал не paint_ и с префиксом trim_: не попадает в «без префикса»", not lines(good, "без префикса") or "trim_inscriptions" not in "".join(lines(good, "без префикса")))

    opq = build(alpha="OPAQUE")
    check("надписи: alphaMode OPAQUE это ERROR", len([ln for ln in lines(opq, "[ERROR]") if "alphaMode OPAQUE" in ln]) == 1, lines(opq, "OPAQUE"))
    blend = build(alpha="BLEND")
    check("надписи: alphaMode BLEND это WARN про альфа-отсечение", len([ln for ln in lines(blend, "[WARN]") if "BLEND" in ln and "trim_inscriptions" in ln]) == 1, lines(blend, "BLEND"))
    notex = build(texture=False)
    check("надписи: нет текстуры цвета это ERROR", len([ln for ln in lines(notex, "[ERROR]") if "без текстуры цвета" in ln]) == 1, lines(notex, "текстуры"))
    big = build(atlas=(4096, 64))
    check("надписи: атлас шире 2048 это WARN", len([ln for ln in lines(big, "[WARN]") if "больше предела 2048" in ln]) == 1, lines(big, "предела"))
    bq = build(bad_quads=True)
    check("надписи: не квадраты (3 вершины лишние треугольники) это WARN", len([ln for ln in lines(bq, "[WARN]") if "ожидаются квадраты" in ln]) == 1, lines(bq, "квадрат"))
    other = build(name="paint_inscriptions")
    check("другое имя материала проверку надписей не включает (обычные правила прозрачности)", not lines(other, "Надписи:") and len(lines(other, "прозрачный")) in (0, 1) and not lines(other, "ожидаются квадраты"))

# ---------------------------------------------------------------- 3. I6: «Текст в меш»

if loaded:
    check("poly_tris: треугольник 1, четырёхугольник 2, пятиугольник 3, вырожденный 0", [mod.poly_tris(p) for p in ((0, 1, 2), (0, 1, 2, 3), (0, 1, 2, 3, 4), (0, 1))] == [1, 2, 3, 0])
    check("srgb_to_linear: обратно к linear_to_srgb", all(abs(mod.srgb_to_linear(mod.linear_to_srgb(c)) - c) < 1e-9 for c in (0.0, 0.002, 0.2, 0.5, 1.0)))
    # плоский квадрат лицом вверх (+Z) и его двойник лицом вниз (-Z)
    front = [(0, 0, 0), (1, 0, 0), (1, 1, 0), (0, 1, 0)]
    verts = front + [(0, 0, 0), (0, 1, 0), (1, 1, 0), (1, 0, 0)]
    nv, npol = mod.strip_back_caps(verts, [(0, 1, 2, 3), (4, 5, 6, 7)], 0.0)
    check("strip_back_caps: вторая сторона плоского текста убрана вместе с лишними вершинами", len(npol) == 1 and len(nv) == 4 and npol[0] == (0, 1, 2, 3), (nv, npol))
    # коробка толщиной 0.01 с z от -0.005 до 0.005: убирается нижняя крышка, меш сдвигается на Z=0
    bx = [(0, 0, -0.005), (1, 0, -0.005), (1, 1, -0.005), (0, 1, -0.005), (0, 0, 0.005), (1, 0, 0.005), (1, 1, 0.005), (0, 1, 0.005)]
    polys = [(3, 2, 1, 0), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)]
    nv, npol = mod.strip_back_caps(bx, polys, 0.01)
    check("strip_back_caps: у коробки убрана нижняя крышка (5 граней), боковые и лицевая остались", len(npol) == 5 and len(nv) == 8, (len(npol), len(nv)))
    check("strip_back_caps: толщина больше 0 сдвигает меш: низ на Z=0, верх на 0.01", abs(min(v[2] for v in nv)) < 1e-12 and abs(max(v[2] for v in nv) - 0.01) < 1e-12, [v[2] for v in nv])
    nv0, _ = mod.strip_back_caps(bx, polys, 0.0)
    check("strip_back_caps: при толщине 0 сдвига нет", min(v[2] for v in nv0) == -0.005)
    check("strip_back_caps: счёт треугольников коробки без нижней крышки = 5 граней x 2", sum(mod.poly_tris(p) for p in npol) == 10)
    got = [o.name for o in mod.collect_texts(types.SimpleNamespace(objects=[Obj("a", cols=["EC_text3d_src"]), Obj("b", cols=["EC_text_src"]), Obj("txm_c")]), set(), "txm_", "EC_text3d_src")]
    check("collect_texts: у I6 свои исходники (EC_text3d_src) и префикс, коллекция атласа I5 не мешается", got == ["a", "txm_c"], got)
    mod.find_body = lambda sc: []
    it = mod.bake_lettering(None, [Obj("t")], 3, 0.0, 3.0, 2000)
    check("bake_lettering: нет кузова: ERROR про role = body", len(it) == 1 and it[0][0] == "ERROR" and "role = body" in it[0][1], it)
    mod.find_body = lambda sc: [Obj("body", "MESH")]
    it = mod.bake_lettering(None, [], 3, 0.0, 3.0, 2000)
    check("bake_lettering: нет Text: ERROR с подсказкой про префикс", len(it) == 1 and it[0][0] == "ERROR" and "префикс" in it[0][1].lower(), it)


def build_let(quads, uv=False):
    return build(quads=quads, alpha="OPAQUE", texture=False, name="trim_lettering", uv=uv)


if loaded:
    small = build_let(20)
    check("объёмные надписи: preflight не падает, строка с числом треугольников", "Итог:" in small and len(lines(small, "Объёмные надписи: 40 треугольников")) == 1, lines(small, "Объёмные"))
    check("объёмные надписи: мало треугольников, предупреждения нет", not lines(small, "Объёмные надписи занимают"))
    check("объёмные надписи: меш без UV не даёт «нет UV0» и не считается «мешем без UV2»",
          not [ln for ln in lines(small, "UV0") if "Inscriptions" in ln] and not lines(small, "UV2 (TEXCOORD_1) нет у"), lines(small, "UV"))
    check("объёмные надписи: материал trim_lettering непрозрачный, замечаний про прозрачность и префикс нет", not lines(small, "прозрачный") and not [ln for ln in lines(small, "без префикса") if "trim_lettering" in ln])
    many = build_let(1100)
    check("объёмные надписи: 2200 треугольников это WARN с советом про «Текст в текстуру»",
          len([ln for ln in lines(many, "[WARN]") if "Объёмные надписи занимают 2200" in ln and "Текст в текстуру" in ln]) == 1, lines(many, "Объёмные"))
    check("объёмные надписи: у обычного меша с UV и не trim_lettering замечание про UV0 остаётся", len(lines(build(quads=2, uv=False), "UV0")) >= 1)

# ---------------------------------------------------------------- 4. I8c: табличка в атласе (с I8d: без фона, поля от букв, значения в см)

if loaded:
    import numpy as np
    check("rgb_hex: '#rrggbb' по трём числам, зажим 0..1", mod.rgb_hex((1.0, 0.0, 0.5)) == "#ff0080" and mod.rgb_hex((2.0, -1.0, 0.0)) == "#ff0000")
    d0 = (0.1, 0.2, 0.3)
    check("parse_color: '#rrggbb', '#rrggbbaa', последовательность 3 и 4 чисел; мусор, короткая запись, пустое дают значение по умолчанию",
          mod.parse_color("#ff8000", d0) == (1.0, 128 / 255.0, 0.0) and mod.parse_color("#ff800080", d0)[0] == 1.0 and mod.parse_color((0.5, 0.25, 1.0, 1.0), d0) == (0.5, 0.25, 1.0)
          and mod.parse_color("мусор", d0) == d0 and mod.parse_color("#abc", d0) == d0 and mod.parse_color(None, d0) == d0 and mod.parse_color((1, 2), d0) == d0 and mod.parse_color("#gg0000", d0) == d0)
    check("sanitize_plate: не словарь это None; пустой словарь даёт значения по умолчанию, как в игре (белый фон, чёрная рамка 1 см, поля 3 см, радиус 2 см)",
          mod.sanitize_plate(None) is None and mod.sanitize_plate("x") is None
          and mod.sanitize_plate({}) == {"bg": (1.0, 1.0, 1.0), "frame": (0.0, 0.0, 0.0), "frame_mm": 10.0, "pad_cm": 3.0, "radius_cm": 2.0})
    wild = mod.sanitize_plate({"bg": "#ff0000", "frame_mm": 999, "pad_cm": -5, "radius_cm": "строка"})
    check("sanitize_plate: числа зажимаются теми же границами, что в игре (рамка до 50 мм, поля от 0, не число даёт значение по умолчанию)",
          wild["bg"] == (1.0, 0.0, 0.0) and wild["frame_mm"] == 50.0 and wild["pad_cm"] == 0.0 and wild["radius_cm"] == 2.0)
    check("без фона: пустой bg, none или transparent это None (только рамка); отсутствие bg это белый фон",
          mod.sanitize_plate({"bg": ""})["bg"] is None and mod.sanitize_plate({"bg": "none"})["bg"] is None and mod.sanitize_plate({"bg": "Transparent"})["bg"] is None
          and mod.sanitize_plate({"frame": "#ff0000"})["bg"] == (1.0, 1.0, 1.0))
    check("plate_from_props: без plate или с plate = 0 это None; со свойствами табличка; обратное plate_props совпадает",
          mod.plate_from_props({}) is None and mod.plate_from_props({"plate": 0, "plate_bg": "#ff0000"}) is None
          and mod.plate_from_props({"plate": 1}) == mod.sanitize_plate({})
          and mod.plate_from_props(mod.plate_props(mod.sanitize_plate({"bg": "#2255aa", "frame": "#ffd400", "frame_mm": 4.0, "pad_cm": 2.0, "radius_cm": 1.5})))
          == mod.sanitize_plate({"bg": "#2255aa", "frame": "#ffd400", "frame_mm": 4.0, "pad_cm": 2.0, "radius_cm": 1.5}))
    check("без фона через свойства: plate_bg пустой это None, ключа plate_bg нет это белый; plate_props пишет пустую строку для None и читает обратно",
          mod.plate_from_props({"plate": 1, "plate_bg": ""})["bg"] is None and mod.plate_from_props({"plate": 1})["bg"] == (1.0, 1.0, 1.0)
          and mod.plate_props(mod.sanitize_plate({"bg": ""}))["plate_bg"] == "" and mod.plate_from_props(mod.plate_props(mod.sanitize_plate({"bg": ""})))["bg"] is None)
    check("plate_props: все ключи Custom Properties (plate, plate_bg, plate_frame, мм и см), цвета строками",
          set(mod.plate_props(mod.sanitize_plate({}))) == set(mod.PLATE_PROP_KEYS) and mod.plate_props(mod.sanitize_plate({}))["plate_bg"] == "#ffffff")
    check("ink_bounds: границы букв (x1, y1 не включая); пустая альфа это None",
          mod.ink_bounds(np.pad(np.ones((4, 10)), ((3, 3), (5, 5)))) == (5, 3, 15, 7) and mod.ink_bounds(np.zeros((5, 5))) is None)
    # плашка: буквы 4 x 10 px из единиц в кадре 10 x 20 (кадр шире букв: поля строки). 5 мм/px: рамка 3 мм это 1 px, поля 1.5 см это 3 px, радиус 3 см это 6 px
    txt = np.zeros((10, 20))
    txt[3:7, 5:15] = 1.0
    plate = mod.sanitize_plate({"bg": (0.0, 0.0, 1.0), "frame": (1.0, 1.0, 0.0), "frame_mm": 3.0, "pad_cm": 1.5, "radius_cm": 3.0})
    cp = mod.compose_plate(txt, (1.0, 1.0, 1.0), plate, 5.0)
    m = 1 + 3
    check("compose_plate: размер = буквы плюс по рамке и полям с каждой стороны (поля от букв, а не от кадра: 18 x 12), центр букв совпадает с центром кадра",
          cp["w"] == 10 + 2 * m and cp["h"] == 4 + 2 * m and cp["rgb"].shape == (cp["h"], cp["w"], 3) and cp["alpha"].shape == (cp["h"], cp["w"]) and cp["dx"] == 0.0 and cp["dy"] == 0.0)
    shifted = np.zeros((10, 20))
    shifted[0:4, 0:10] = 1.0
    sc = mod.compose_plate(shifted, (1.0, 1.0, 1.0), plate, 5.0)
    check("compose_plate: буквы в углу кадра: сдвиг центра квадрата от центра кадра (dx = -5, dy = -3 px), размер тот же", sc["dx"] == -5.0 and sc["dy"] == -3.0 and sc["w"] == cp["w"] and sc["h"] == cp["h"])
    check("compose_plate: скруглённый угол прозрачный; верхний край плашки это цвет рамки, непрозрачный",
          cp["alpha"][0, 0] == 0.0 and cp["alpha"][0, cp["w"] // 2] == 1.0 and tuple(np.rint(cp["rgb"][0, cp["w"] // 2])) == (1.0, 1.0, 0.0))
    check("compose_plate: под рамкой поле цвета фона (синее), буквы белые, между рамкой и буквами фон",
          tuple(np.rint(cp["rgb"][2, cp["w"] // 2])) == (0.0, 0.0, 1.0) and tuple(np.rint(cp["rgb"][m + 2, m + 5])) == (1.0, 1.0, 1.0) and tuple(np.rint(cp["rgb"][m - 1, m + 5])) == (0.0, 0.0, 1.0))
    check("compose_plate: поля равны со всех сторон: ряд сразу над буквами и сразу под ними, колонка слева и справа лежат на фоне, а на расстоянии поля внутри кадра",
          all(tuple(np.rint(cp["rgb"][ry, cx])) == (0.0, 0.0, 1.0) for ry, cx in ((m - 1, m + 5), (m + 4, m + 5))) and all(tuple(np.rint(cp["rgb"][ry, cx])) == (0.0, 0.0, 1.0) for ry, cx in ((m + 2, m - 1), (m + 2, m + 10))))
    check("compose_plate: непрозрачна внутри (углы не считаем): alpha центра и букв 1", cp["alpha"][cp["h"] // 2, cp["w"] // 2] == 1.0 and cp["alpha"][m + 2, m + 5] == 1.0)
    flat = mod.compose_plate(txt, (0.0, 0.0, 0.0), mod.sanitize_plate({"frame_mm": 0, "pad_cm": 0, "radius_cm": 0}), 5.0)
    check("compose_plate: без рамки, полей и скругления плашка равна рамке букв (10 x 4), поля нет: край кадра занят буквой (чёрной), непрозрачный",
          flat["w"] == 10 and flat["h"] == 4 and flat["alpha"][0, 0] == 1.0 and tuple(np.rint(flat["rgb"][0, 0])) == (0.0, 0.0, 0.0))
    half = np.zeros((10, 20))
    half[3:7, 5:15] = 0.5
    hf = mod.compose_plate(half, (0.0, 0.0, 0.0), mod.sanitize_plate({"frame_mm": 0, "pad_cm": 0, "radius_cm": 0}), 5.0)
    check("compose_plate: полупрозрачная буква на белом фоне даёт серый, альфа 1 (текст поверх плашки)", abs(hf["rgb"][1, 1][0] - 0.5) < 1e-6 and hf["alpha"][1, 1] == 1.0)
    check("compose_plate: без букв (пустая альфа) это None", mod.compose_plate(np.zeros((6, 6)), (0, 0, 0), plate, 5.0) is None)
    # без фона: внутри прозрачно, рамка непрозрачна, буквы цветом текста; цвет под нулевой альфой (мипы)
    nf_plate = mod.sanitize_plate({"bg": "", "frame": (1.0, 1.0, 0.0), "frame_mm": 3.0, "pad_cm": 1.5, "radius_cm": 3.0})
    nf = mod.compose_plate(txt, (1.0, 0.0, 0.0), nf_plate, 5.0)
    check("без фона: внутри рамки прозрачно (между рамкой и буквами), рамка жёлтая непрозрачная, буквы красные непрозрачные",
          nf["alpha"][m - 1, m + 5] == 0.0 and nf["alpha"][0, nf["w"] // 2] == 1.0 and tuple(np.rint(nf["rgb"][0, nf["w"] // 2])) == (1.0, 1.0, 0.0)
          and nf["alpha"][m + 2, m + 5] == 1.0 and tuple(np.rint(nf["rgb"][m + 2, m + 5])) == (1.0, 0.0, 0.0))
    check("без фона: цвет под нулевой альфой сохранён (внутри цвет букв, снаружи цвет рамки): в мипах нет чёрной каймы",
          tuple(np.rint(nf["rgb"][m - 1, m + 5])) == (1.0, 0.0, 0.0) and tuple(np.rint(nf["rgb"][0, 0])) == (1.0, 1.0, 0.0))
    # сборка атласа: цвет по пикселям, поле ячейки цвета рамки
    items = [{"alpha": cp["alpha"], "rgb": cp["rgb"], "color": plate["frame"]}]
    pk = mod.pack_rects([(cp["w"] + 16, cp["h"] + 16)])
    atl = mod.compose_atlas(items, pk[0], pk[1], pk[2], 8)
    x0, y0 = pk[0][0]
    check("compose_atlas с rgb: пиксели таблички на месте (рамка жёлтая, поле синее, буквы белые), угол ячейки прозрачный",
          tuple(atl[y0 + 8 + m + 2, x0 + 8 + m + 5, :3]) == (255, 255, 255) and tuple(atl[y0 + 8, x0 + 8 + cp["w"] // 2, :3]) == (255, 255, 0)
          and tuple(atl[y0 + 8 + 2, x0 + 8 + cp["w"] // 2, :3]) == (0, 0, 255) and atl[y0 + 8, x0 + 8, 3] == 0)
    check("compose_atlas с rgb: поле ячейки хранит цвет рамки (мипы без тёмной каймы), альфа поля 0",
          tuple(atl[y0, x0, :3]) == (255, 255, 0) and atl[y0, x0, 3] == 0 and tuple(atl[y0 + 3, x0 + 3, :3]) == (255, 255, 0))
    plain_items = [{"alpha": txt, "color": (1.0, 0.0, 0.0)}]
    pp = mod.pack_rects([(20 + 16, 10 + 16)])
    pa = mod.compose_atlas(plain_items, pp[0], pp[1], pp[2], 8)
    check("compose_atlas без rgb (обычная надпись I5) работает как раньше: цвет надписи на всю ячейку, альфа в буквах",
          tuple(pa[pp[0][0][1] + 8 + 4, pp[0][0][0] + 8 + 6, :3]) == (255, 0, 0) and pa[pp[0][0][1] + 8 + 4, pp[0][0][0] + 8 + 6, 3] == 255 and pa[pp[0][0][1] + 8, pp[0][0][0] + 8, 3] == 0)

# ---------------------------------------------------------------- 5. шаблоны ролей и имена (I8d)

if loaded:
    ids = [r[0] for r in mod.ROLE_PRESETS]
    check("шаблоны ролей: добавлены coupler_f и coupler_r (сцепки), фары headlight_f и headlight_r, узел тележки unit_bogie_1",
          all(i in ids for i in ("coupler_f", "coupler_r", "headlight_f", "headlight_r", "unit_bogie_1")))
    check("шаблоны ролей: слова front, rear, left, right в именах заменены буквами; прежних headlight_front, headlight_rear, unit_1 нет",
          not any(w in i for i in ids for w in ("front", "rear", "left", "right")) and "unit_1" not in ids and "headlight_front" not in ids)
    check("UNIT_RE: unit_bogie_<n> и прежнее unit_<n> это узлы тележки, другое (unit_other_1, unit_) нет; номер читается",
          all(mod.UNIT_RE.match(n) for n in ("unit_1", "unit_bogie_1", "unit_bogie_12")) and not any(mod.UNIT_RE.match(n) for n in ("unit_other_1", "unit_", "unit_bogie_", "unit_bogie_1a"))
          and mod.UNIT_RE.match("unit_bogie_7").group(1) == "7" and mod.UNIT_OLD_RE.match("unit_3") and not mod.UNIT_OLD_RE.match("unit_bogie_3"))
    check("next_unit_number: следующий номер считается по обоим написаниям (unit_1 и unit_bogie_3 дают 4)", mod.next_unit_number(["unit_1", "unit_bogie_3", "body"]) == 4)

# ---------------------------------------------------------------- 6. встроенные картинки и импорт Godot

if loaded:
    IMP1 = "[params]\nmeshes/ensure_tangents=true\ngltf/embedded_image_handling=1\ngltf/texture_map_mode=1\n"
    check("patch_import_text: режим 1 (извлечь) и 0 (отбросить) переставляются на 3, остальные строки без изменений",
          mod.patch_import_text(IMP1) == (IMP1.replace("handling=1", "handling=3"), 1)
          and mod.patch_import_text(IMP1.replace("handling=1", "handling=0"))[1] == 0 and "handling=3" in mod.patch_import_text(IMP1.replace("handling=1", "handling=0"))[0])
    check("patch_import_text: режим 2 и 3 (выбор автора), нет ключа: текст не меняется, прежнее значение None",
          mod.patch_import_text(IMP1.replace("handling=1", "handling=2")) == (IMP1.replace("handling=1", "handling=2"), None)
          and mod.patch_import_text(IMP1.replace("handling=1", "handling=3"))[1] is None and mod.patch_import_text("[params]\na=1\n") == ("[params]\na=1\n", None))
    check("patch_import_text: перевод строки CRLF сохраняется", mod.patch_import_text(IMP1.replace("\n", "\r\n"))[0] == IMP1.replace("handling=1", "handling=3").replace("\n", "\r\n"))
    withfiles = build(files={"t.glb.import": IMP1, "t_atlas.png": "старая вынесенная копия"})
    check("glb_embedded_image_names: имена встроенных картинок (atlas); у файла без картинок и несуществующего пусто",
          mod.glb_embedded_image_names(LAST_GLB[0]) == ["atlas"] and mod.glb_embedded_image_names(SRC) == [] and mod.glb_embedded_image_names("нет такого.glb") == [])
    check("preflight: импорт Godot в режиме 1 это WARN про вынос текстур в файлы (и что они не обновляются)", len([ln for ln in lines(withfiles, "[WARN]") if "Embedded Image Handling = 1" in ln and "не обновляет" in ln]) == 1, lines(withfiles, "Embedded"))
    check("preflight: рядом лежит вынесенная Godot копия t_atlas.png: WARN со списком устаревших файлов", len([ln for ln in lines(withfiles, "[WARN]") if "t_atlas.png" in ln and "вынесенные Godot" in ln]) == 1, lines(withfiles, "вынесенные"))
    ok3 = build(files={"t.glb.import": IMP1.replace("handling=1", "handling=3")})
    check("preflight: режим 3 и нет вынесенных файлов: замечаний про импорт и копии нет", not lines(ok3, "Embedded Image Handling") and not lines(ok3, "вынесенные Godot"), lines(ok3, "Embedded"))
    no_import = build()
    check("preflight: .import ещё нет (модель не импортирована): только INFO с советом выбрать «Embed as Uncompressed»", len([ln for ln in lines(no_import, "[INFO]") if "Embed as Uncompressed" in ln]) == 1 and not lines(no_import, "Embedded Image Handling ="), lines(no_import, "Embed"))
    # patch_glb_import: правит файл, возвращает сообщения, второй запуск ничего не делает
    pg = build(files={"t.glb.import": IMP1, "t_atlas.png": "старая копия"})
    msgs = mod.patch_glb_import(LAST_GLB[0])
    imp_text = open(LAST_GLB[0] + ".import", encoding="utf-8").read()
    check("patch_glb_import: .import переставлен на 3, в отчёте INFO про это и WARN про устаревшую вынесенную копию t_atlas.png (не удаляется)",
          "handling=3" in imp_text and any(m[0] == "INFO" and "переставлен на 3" in m[1] for m in msgs) and any(m[0] == "WARN" and "t_atlas.png" in m[1] for m in msgs)
          and os.path.exists(os.path.join(os.path.dirname(LAST_GLB[0]), "t_atlas.png")))
    msgs2 = mod.patch_glb_import(LAST_GLB[0])
    check("patch_glb_import: второй запуск не меняет .import (режим уже 3), про устаревшую копию предупреждение остаётся", not any("переставлен" in m[1] for m in msgs2) and any("t_atlas.png" in m[1] for m in msgs2))
    check("patch_glb_import: модель без встроенных картинок: пусто, файлов не трогает", mod.patch_glb_import(SRC) == [])

print()
if fails:
    print("FAIL: %d" % len(fails))
    sys.exit(1)
print("Inscription bake: OK")
