#!/usr/bin/env python3
"""Проверка отчёта UV2 для кисти Library:  python tools/test_uv2_report.py

1. tools/glb_preflight.py --brush на data/models/wagon_coal_01/wagon_coal_01.glb: строка атласа UV2 даёт тексель при слое 1024 и 2048.
2. Функции tools/blender/ec_model_tools.py без Blender (модуль bpy подменён заглушкой): площади UV2 и поверхности, отчёт, вес uv2_weight,
   доля листа, поле упаковки в пикселях.
"""
import importlib.util
import math
import os
import re
import subprocess
import sys
import types

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
GLB = os.path.join(ROOT, "data", "models", "wagon_coal_01", "wagon_coal_01.glb")
fails = []


def check(label, ok, extra=""):
    print(("PASS " if ok else "FAIL ") + label + ("" if ok else "  " + str(extra)))
    if not ok:
        fails.append(label)


# ---- 1. preflight
out = subprocess.run([sys.executable, os.path.join(HERE, "glb_preflight.py"), GLB, "--brush"], capture_output=True, text=True).stdout
m = re.search(r"занято (\d+)% листа.*тексель около ([\d.]+) см, при слое 2048 около ([\d.]+) см", out)
check("glb_preflight --brush: занятость листа, тексель при 1024 и при 2048", m is not None, out[-400:])
if m:
    t1024, t2048 = float(m.group(2)), float(m.group(3))
    check("тексель при 2048 вдвое меньше, чем при 1024 (%.1f и %.1f см)" % (t1024, t2048), abs(t1024 / t2048 - 2.0) < 0.1)


# ---- 2. функции Blender-скрипта с заглушкой bpy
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


class V2:
    def __init__(self, x, y):
        self.x, self.y = x, y


class Loop:
    def __init__(self, x, y):
        self._uv = V2(x, y)

    @property
    def uv(self):
        return self._uv

    @uv.setter
    def uv(self, v):
        self._uv = V2(v[0], v[1])


class Poly:
    def __init__(self, start, cnt, area):
        self.loop_start, self.loop_total, self.area = start, cnt, area


class Layer:
    def __init__(self, data):
        self.data = data


class Layers(list):
    active_index = 5

    def remove(self, item):
        super().remove(item)


class Mesh:
    def __init__(self, loops, polys, name="m"):
        self.uv_layers = Layers([Layer([]), Layer(loops)])
        self.polygons = polys
        self.name = name


class Obj:
    def __init__(self, name, props=None):
        self.name, self.props = name, props or {}
        self.matrix_world = types.SimpleNamespace(to_scale=lambda: types.SimpleNamespace(x=1.0, y=1.0, z=1.0))

    def get(self, k, d=None):
        return self.props.get(k, d)

    def __setitem__(self, k, v):
        self.props[k] = v


if loaded:
    # квадрат 0.5 x 0.5 листа из двух треугольников (площадь UV2 0.25), поверхность 4 м2; квадрат 0.1 x 0.1 (0.01), поверхность 1 м2
    big = Mesh([Loop(0, 0), Loop(0.5, 0), Loop(0.5, 0.5), Loop(0, 0.5)], [Poly(0, 4, 4.0)])
    small = Mesh([Loop(0.6, 0.6), Loop(0.7, 0.6), Loop(0.7, 0.7), Loop(0.6, 0.7)], [Poly(0, 4, 1.0)])
    ob, os_ = Obj("body"), Obj("wheel", {"uv2_weight": 0.25})
    mod.mesh_datas = lambda scene: [(ob, big), (os_, small)]
    rows = mod.uv2_stats(None)
    check("uv2_stats: площадь UV2 квадрата 0.5 = 0.25 листа, поверхность 4 м2", len(rows) == 2 and abs(rows[0][3] - 0.25) < 1e-9 and abs(rows[0][2] - 4.0) < 1e-9, rows)
    text = mod.format_uv2_stats(rows, (1024, 2048))
    t1024 = 100.0 * math.sqrt(5.0 / (0.26 * 1024 * 1024))
    check("format_uv2_stats: итог занято 26.0%% и тексель %.2f см при 1024" % t1024, "занято 26.0% листа" in text and ("около %.1f см" % t1024) in text, text)
    low = mod.format_uv2_stats([("a", 10, 100.0, 0.01)], (1024, 2048))
    check("format_uv2_stats: при заполнении меньше 25% совет про поле и uv2_weight", "uv2_weight" in low and "поле" in low.lower(), low)
    check("uv2_weight_of: из свойства, зажато в пределы", mod.uv2_weight_of(os_) == 0.25 and mod.uv2_weight_of(Obj("x", {"uv2_weight": 99})) == mod.UV2_WEIGHT_MAX
          and mod.uv2_weight_of(Obj("x", {"uv2_weight": "мусор"})) == 1.0 and mod.uv2_weight_of(ob) == 1.0)
    done = mod.apply_uv2_weights([(ob, big), (os_, small)])
    ux = [d.uv.x for d in small.uv_layers[1].data]
    check("apply_uv2_weights: вес 0.25 сжимает UV2 меша к его центру, у веса 1 UV не меняются", len(done) == 1 and abs((max(ux) - min(ux)) - 0.025) < 1e-9
          and abs(big.uv_layers[1].data[2].uv.x - 0.5) < 1e-9, (done, ux))
    cx = sum(ux) / 4
    check("apply_uv2_weights: центр меша на месте (0.65)", abs(cx - 0.65) < 1e-9, cx)
    s = "Лист UV2 занят на 57%"
    check("decode_console: UTF-8 как есть, cp1251 расшифровывается, а не превращается в «?»", mod.decode_console(s.encode("utf-8")) == s and mod.decode_console(s.encode("cp1251")) == s)

if loaded:
    check("uv_plan: нет карт, одна карта, две карты без и с пересозданием", mod.uv_plan(0) == (True, True, False) and mod.uv_plan(1) == (False, True, False)
          and mod.uv_plan(2) == (False, False, False) and mod.uv_plan(2, True) == (False, False, True) and mod.uv_plan(3, True) == (False, False, True))
    a, b = Obj("a"), Obj("b", {"uv2_weight": 1.0})
    n = mod.add_uv2_weight([a, b], 0.25)
    check("add_uv2_weight: свойство записано всем переданным (%d)" % n, n == 2 and a.props["uv2_weight"] == 0.25 and b.props["uv2_weight"] == 0.25)
    mod.add_uv2_weight([a], 99)
    check("add_uv2_weight: значение зажато в пределы", a.props["uv2_weight"] == mod.UV2_WEIGHT_MAX)
    m1 = Mesh([Loop(0, 0)], [], "m1")
    m2 = Mesh([Loop(0, 0)], [], "m2")
    m2.uv_layers.pop(1)     # у второго меша одна карта
    mod.mesh_datas = lambda scene: [(Obj("o1"), m1), (Obj("o2"), m2), (Obj("o1b"), m1)]
    gone = mod.remove_uv2(None)
    check("remove_uv2: у меша с двумя картами убрана вторая, у меша с одной ничего, общий меш один раз", gone == ["o1"] and len(m1.uv_layers) == 1 and len(m2.uv_layers) == 1
          and m1.uv_layers.active_index == 0, (gone, len(m1.uv_layers)))

if fails:
    print("\nFAIL: %d" % len(fails))
    sys.exit(1)
print("\nUV2 report: OK")
