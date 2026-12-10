#!/usr/bin/env python3
"""Проверка .tscn/.tres файлов без запуска Godot.

Ловит самые частые ошибки, из-за которых сцена не открывается:
  * битые ссылки на скрипты, шейдеры, текстуры, вложенные сцены;
  * использование sub_resource, которого нет;
  * обращение к node, которого нет (parent="...");
  * дубликаты имён узлов;
  * неверный заголовок gd_scene.

Запуск:
    python3 tools/validate_scenes.py
"""
from __future__ import annotations

import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

RES_EXT = {
    "Script": ".gd",
    "Shader": ".gdshader",
    "Texture2D": ".png",
    "PackedScene": ".tscn",
    "Environment": "",
}

errors: list[str] = []
warnings: list[str] = []


def resolve(path: str) -> str:
    rel = path.replace("res://", "").split("::")[0]
    return os.path.join(ROOT, rel)


def check_file(path: str) -> None:
    rel = os.path.relpath(path, ROOT)
    try:
        text = open(path, encoding="utf-8").read()
    except UnicodeDecodeError:
        errors.append(f"{rel}: не UTF-8")
        return

    lines = text.splitlines()
    if not lines or not lines[0].startswith("[gd_scene") and not lines[0].startswith("[gd_resource"):
        if path.endswith(".tscn"):
            errors.append(f"{rel}: нет заголовка [gd_scene]")
        return

    # Собираем объявления
    declared_subs: set[str] = set()
    declared_ext: set[str] = set()
    nodes: dict[str, str] = {}  # имя -> parent

    for ln in lines:
        m = re.match(r'\[sub_resource\s+type="([^"]+)"\s+id="([^"]+)"', ln)
        if m:
            declared_subs.add(m.group(2))
            continue
        m = re.match(r'\[ext_resource\s+type="([^"]+)"[^\]]*path="([^"]+)"[^\]]*id="([^"]+)"', ln)
        if m:
            rtype, rpath, rid = m.group(1), m.group(2), m.group(3)
            declared_ext.add(rid)
            target = resolve(rpath)
            if not os.path.exists(target):
                errors.append(f"{rel}: ext_resource {rid} -> файла нет: {rpath}")
            continue

    # Проверяем использование SubResource("...") и ExtResource("...")
    for used in re.findall(r'SubResource\("([^"]+)"\)', text):
        if used not in declared_subs:
            errors.append(f"{rel}: используется несуществующий sub_resource '{used}'")
    for used in re.findall(r'ExtResource\("([^"]+)"\)', text):
        if used not in declared_ext:
            errors.append(f"{rel}: используется несуществующий ext_resource '{used}'")

    # Дерево узлов
    node_names: set[str] = set()
    for ln in lines:
        m = re.match(r'\[node\s+name="([^"]+)"(?:\s+type="([^"]+)")?(?:\s+parent="([^"]+)")?', ln)
        if not m:
            continue
        name, ntype, parent = m.group(1), m.group(2), m.group(3)
        if parent in (None, "", "."):
            full = name
        else:
            full = f"{parent}/{name}"
        if full in node_names:
            errors.append(f"{rel}: дубликат узла '{full}'")
        node_names.add(full)
        if parent and parent not in (".",) and parent not in node_names:
            errors.append(f"{rel}: узел '{name}' ссылается на несуществующего родителя '{parent}'")

    # Шейдеры: ссылки на include и uniforms не проверяем, но ловим пустой shader
    if path.endswith(".gdshader"):
        if "shader_type" not in text:
            errors.append(f"{rel}: нет shader_type")


def check_gdshader(path: str) -> None:
    rel = os.path.relpath(path, ROOT)
    text = open(path, encoding="utf-8").read()
    if not re.search(r"^\s*(shader_type|render_mode)\b", text, re.M):
        errors.append(f"{rel}: нет shader_type")
    # Баланс скобок
    for open_c, close_c in (("{", "}"), ("(", ")")):
        if text.count(open_c) != text.count(close_c):
            errors.append(
                f"{rel}: несбалансированные {open_c}{close_c} "
                f"({text.count(open_c)} / {text.count(close_c)})"
            )
    if "void fragment()" not in text and "void sky()" not in text and "void vertex()" not in text:
        warnings.append(f"{rel}: нет ни vertex/fragment/sky — возможно, пустой шейдер")


def main() -> int:
    for dirpath, _dirnames, filenames in os.walk(ROOT):
        if ".git" in dirpath:
            continue
        for fn in filenames:
            full = os.path.join(dirpath, fn)
            if fn.endswith((".tscn", ".tres")):
                check_file(full)
            elif fn.endswith(".gdshader"):
                check_gdshader(full)

    # Проверка project.godot
    proj = os.path.join(ROOT, "project.godot")
    if os.path.exists(proj):
        text = open(proj, encoding="utf-8").read()
        for m in re.finditer(r'path="res://([^"]+)"', text):
            if not os.path.exists(os.path.join(ROOT, m.group(1))):
                errors.append(f"project.godot: нет файла res://{m.group(1)}")
        for m in re.finditer(r'(?:run/main_scene|config/icon)="res://([^"]+)"', text):
            if not os.path.exists(os.path.join(ROOT, m.group(1))):
                errors.append(f"project.godot: нет файла res://{m.group(1)}")

    # Проверка шрифтового материала post-fx: файл шейдера должен существовать
    for path in ("shaders/post_fx.gdshader", "shaders/asphalt.gdshader"):
        if not os.path.exists(os.path.join(ROOT, path)):
            errors.append(f"нет шейдера {path}")

    for w in warnings:
        print(f"WARN  {w}")
    for e in errors:
        print(f"ERROR {e}")

    if errors:
        print(f"\nПровал: {len(errors)} ошибок, {len(warnings)} предупреждений")
        return 1
    print(f"OK: ошибок нет, {len(warnings)} предупреждений")
    return 0


if __name__ == "__main__":
    sys.exit(main())
