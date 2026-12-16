#!/usr/bin/env python3
"""building_pack_fixture: эталонный пакет блоков зданий в .glb без Blender (ATTN_29 §29.10, этап BG1).

Только стандартная библиотека Python 3.8+. Строит тот же эталон, что кнопка «Создать эталон» плагина tools/blender/ec_building_tools.py
(данные берутся из его `ref_blueprint`): корень пакета, блоки фундамента, стены и крыши, окно и слот. Нужен для двух вещей:
  1. data/buildings/packs/ref/ref.glb: эталон для проверки загрузчика Godot (BuildingCatalog, tests/building_catalog_test.tscn).
     Пересобрать:  python tools/building_pack_fixture.py data/buildings/packs/ref/ref.glb
     Когда автор соберёт свой пакет в Blender, его экспорт кладётся рядом отдельной папкой; ref остаётся эталоном для тестов.
  2. tools/test_building_pack.py: проверка, что файл читается и роли и габариты совпадают с эталоном.

Оси: данные эталона в осях Blender (стена вдоль +X, наружу -Y, вверх +Z), в файл они пишутся как у экспортёра Blender (Y вверх):
(x, y, z) -> (x, z, -y). Единицы: 1 единица = 1 ю = 1 см модели H0 (около 0.87 м прототипа).

    python tools/building_pack_fixture.py out.glb [--style ref]
"""
import json
import os
import struct
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "blender"))
import ec_building_tools as T   # noqa: E402  (чистая часть плагина работает без bpy)


def to_gltf(v):
    """Точка из осей Blender в оси glTF"""
    return (v[0], v[2], -v[1])


def box_bounds(lo, hi):
    """Габарит коробки из осей Blender в оси glTF: (min, max)"""
    a, b = to_gltf(lo), to_gltf(hi)
    return tuple(min(a[i], b[i]) for i in range(3)), tuple(max(a[i], b[i]) for i in range(3))


def box_geometry(lo, hi):
    """24 вершины, нормали, индексы коробки (в осях glTF); обход против часовой стрелки снаружи"""
    x0, y0, z0 = lo
    x1, y1, z1 = hi
    faces = [
        ((1, 0, 0), [(x1, y0, z1), (x1, y0, z0), (x1, y1, z0), (x1, y1, z1)]),
        ((-1, 0, 0), [(x0, y0, z0), (x0, y0, z1), (x0, y1, z1), (x0, y1, z0)]),
        ((0, 1, 0), [(x0, y1, z1), (x1, y1, z1), (x1, y1, z0), (x0, y1, z0)]),
        ((0, -1, 0), [(x0, y0, z0), (x1, y0, z0), (x1, y0, z1), (x0, y0, z1)]),
        ((0, 0, 1), [(x0, y0, z1), (x1, y0, z1), (x1, y1, z1), (x0, y1, z1)]),
        ((0, 0, -1), [(x1, y0, z0), (x0, y0, z0), (x0, y1, z0), (x1, y1, z0)]),
    ]
    pos, nor, idx = [], [], []
    for n, quad in faces:
        k = len(pos)
        for v in quad:
            pos.append(v)
            nor.append(n)
        idx += [k, k + 1, k + 2, k, k + 2, k + 3]
    return pos, nor, idx


def part_boxes(part):
    """Коробки части в осях Blender: [(lo, hi, индекс материала)]. Окно: рама сзади и тонкое стекло спереди (как в плагине)"""
    lo, hi = part["bmin"], part["bmax"]
    if part["role"].startswith("det_window"):
        frame = ((lo[0], lo[1] + 0.02, lo[2]), hi, 0)
        glass = ((lo[0] + 0.1, lo[1], lo[2] + 0.1), (hi[0] - 0.1, lo[1] + 0.02, hi[2] - 0.1), 1)
        return [frame, glass]
    return [(lo, hi, 0)]


def build(floor_h=3.0, wall_t=0.5, style="ref"):
    """Возвращает (json-словарь glTF, двоичный блок)"""
    parts = T.ref_blueprint(floor_h, wall_t)
    blob = bytearray()
    views, accessors, meshes, materials, nodes = [], [], [], [], []
    mat_index = {}

    def material(name):
        if name not in mat_index:
            r, g, b, a = T.REF_MATERIALS[name]
            m = {"name": name, "pbrMetallicRoughness": {"baseColorFactor": [r, g, b, a], "metallicFactor": 0.0, "roughnessFactor": 0.8}}
            if a < 1.0:
                m["alphaMode"] = "BLEND"
            mat_index[name] = len(materials)
            materials.append(m)
        return mat_index[name]

    def add(data, target, ctype, atype, count, mn=None, mx=None):
        while len(blob) % 4:
            blob.append(0)
        views.append({"buffer": 0, "byteOffset": len(blob), "byteLength": len(data), "target": target})
        blob.extend(data)
        acc = {"bufferView": len(views) - 1, "componentType": ctype, "count": count, "type": atype}
        if mn is not None:
            acc["min"], acc["max"] = list(mn), list(mx)
        accessors.append(acc)
        return len(accessors) - 1

    nodes.append({"name": "pack_root", "extras": {"role": T.ROLE_PACK, "style": style, "module": T.MODULE}, "children": []})
    x = 0.0
    for part in parts:
        prims = []
        for lo, hi, mi in part_boxes(part):
            glo, ghi = box_bounds(lo, hi)
            pos, nor, idx = box_geometry(glo, ghi)
            a_pos = add(b"".join(struct.pack("<3f", *p) for p in pos), 34962, 5126, "VEC3", len(pos), glo, ghi)
            a_nor = add(b"".join(struct.pack("<3f", *n) for n in nor), 34962, 5126, "VEC3", len(nor), (-1, -1, -1), (1, 1, 1))
            a_idx = add(b"".join(struct.pack("<H", i) for i in idx), 34963, 5123, "SCALAR", len(idx))
            prims.append({"attributes": {"POSITION": a_pos, "NORMAL": a_nor}, "indices": a_idx, "material": material(part["mats"][mi])})
        meshes.append({"name": part["role"], "primitives": prims})
        width = part["bmax"][0] - part["bmin"][0]
        is_det = part["role"].startswith("det_")
        node = {"name": part["role"], "mesh": len(meshes) - 1, "extras": {"role": part["role"]},
                "translation": list(to_gltf((x + (width / 2.0 if is_det else 0.0), 0.0, 0.0)))}
        slots = []
        for s in part.get("slots", []):
            slots.append({"name": s["role"], "translation": list(to_gltf(s["ploc"])), "extras": {"role": s["role"], "w": s["w"], "h": s["h"]}})
        if slots:
            node["children"] = []
            for sn in slots:
                nodes.append(sn)
                node["children"].append(len(nodes) - 1)
        nodes.append(node)
        nodes[0]["children"].append(len(nodes) - 1)
        x += width + 1.0
    gltf = {"asset": {"version": "2.0", "generator": "building_pack_fixture.py"}, "scene": 0, "scenes": [{"nodes": [0]}], "nodes": nodes,
            "meshes": meshes, "materials": materials, "accessors": accessors, "bufferViews": views, "buffers": [{"byteLength": len(blob)}]}
    return gltf, bytes(blob)


def to_glb(floor_h=3.0, wall_t=0.5, style="ref"):
    gltf, blob = build(floor_h, wall_t, style)
    js = json.dumps(gltf, separators=(",", ":")).encode("utf-8")
    js += b" " * ((4 - len(js) % 4) % 4)
    blob += b"\x00" * ((4 - len(blob) % 4) % 4)
    total = 12 + 8 + len(js) + 8 + len(blob)
    return b"glTF" + struct.pack("<II", 2, total) + struct.pack("<II", len(js), 0x4E4F534A) + js + struct.pack("<II", len(blob), 0x004E4942) + blob


def main(argv):
    if not argv or argv[0].startswith("-"):
        print(__doc__)
        return 2
    style = "ref"
    if "--style" in argv:
        style = argv[argv.index("--style") + 1]
    out = argv[0]
    os.makedirs(os.path.dirname(os.path.abspath(out)), exist_ok=True)
    with open(out, "wb") as f:
        f.write(to_glb(style=style))
    print("Записано: %s" % out)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
