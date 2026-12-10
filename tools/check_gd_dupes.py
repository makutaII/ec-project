#!/usr/bin/env python3
"""Проверка GDScript без Godot: повторные объявления на уровне класса (var, const, signal, func) и совпадение имени переменной с функцией.
Парсер (gdparse) такое пропускает, а Godot даёт ошибку «Variable ... has the same name as a previously declared variable».

Запуск:  python tools/check_gd_dupes.py [файлы или папки ...]   (по умолчанию core/library и tests)
Код возврата 1, если что-то найдено."""
import collections
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def gd_files(args):
    for a in args or [os.path.join(ROOT, "core", "library"), os.path.join(ROOT, "tests")]:
        if os.path.isfile(a):
            yield a
        for d, _, fs in os.walk(a):
            for f in fs:
                if f.endswith(".gd"):
                    yield os.path.join(d, f)


def check(path):
    out = []
    names = collections.defaultdict(list)
    for i, line in enumerate(open(path, encoding="utf-8").read().split("\n"), 1):
        m = re.match(r"(?:@onready\s+|@export\S*\s+)?(var|const|signal)\s+(\w+)", line)
        if m:
            names[m.group(2)].append(("member", i))
        m = re.match(r"(?:static\s+)?func\s+(\w+)", line)
        if m:
            names[m.group(1)].append(("func", i))
    for n, occ in names.items():
        kinds = {k for k, _ in occ}
        if len(occ) > 1 and (len(kinds) > 1 or kinds == {"member"} or kinds == {"func"}):
            out.append("%s: имя '%s' объявлено повторно (строки %s)" % (path, n, ", ".join(str(i) for _, i in occ)))
    return out


if __name__ == "__main__":
    problems = [p for f in gd_files(sys.argv[1:]) for p in check(f)]
    for p in problems:
        print("FAIL", p)
    print("Повторных объявлений: %d" % len(problems))
    sys.exit(1 if problems else 0)
