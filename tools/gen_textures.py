#!/usr/bin/env python3
"""Генератор бесшовных PBR-текстур для трассы.

Создаёт асфальт (albedo/normal/roughness), бетон и шум луж.
Всё процедурно, без внешних ассетов и лицензий.

Использование:
    python3 tools/gen_textures.py [--size 2048] [--out assets/textures]
"""
from __future__ import annotations

import argparse
import math
import os

import numpy as np
from PIL import Image


def _periodic_value_noise(size: int, cells: int, seed: int) -> np.ndarray:
    """Бесшовный value-noise: решётка cells x cells, плавная интерполяция.

    Использует квинтическую интерполяцию (smootherstep) — она даёт
    более естественную зернистость, чем синусы.
    """
    rng = np.random.default_rng(seed)
    grid = rng.random((cells, cells)).astype(np.float64)

    # Координаты в пространстве решётки
    y, x = np.mgrid[0:size, 0:size].astype(np.float64) / size * cells
    x0 = np.floor(x).astype(np.int64)
    y0 = np.floor(y).astype(np.int64)
    fx = x - x0
    fy = y - y0

    # smootherstep
    ux = fx * fx * fx * (fx * (fx * 6 - 15) + 10)
    uy = fy * fy * fy * (fy * (fy * 6 - 15) + 10)

    # Периодическая индексация гарантирует бесшовность
    xa = x0 % cells
    ya = y0 % cells
    xb = (x0 + 1) % cells
    yb = (y0 + 1) % cells

    n00 = grid[ya, xa]
    n10 = grid[ya, xb]
    n01 = grid[yb, xa]
    n11 = grid[yb, xb]

    nx0 = n00 * (1 - ux) + n10 * ux
    nx1 = n01 * (1 - ux) + n11 * ux
    return nx0 * (1 - uy) + nx1 * uy


def fbm(size: int, base_cells: int, octaves: int, seed: int, gain: float = 0.5) -> np.ndarray:
    """Фрактальный шум из нескольких октав бесшовного value-noise."""
    total = np.zeros((size, size), dtype=np.float64)
    amp = 1.0
    norm = 0.0
    for o in range(octaves):
        cells = base_cells * (2 ** o)
        if cells > size:
            break
        total += amp * _periodic_value_noise(size, cells, seed + o * 97)
        norm += amp
        amp *= gain
    total /= max(norm, 1e-6)
    lo, hi = total.min(), total.max()
    return (total - lo) / max(hi - lo, 1e-6)


def make_asphalt(size: int, seed: int = 7) -> tuple[np.ndarray, np.ndarray, np.ndarray]:
    """Асфальт: крупный рельеф укладки + зерно + гравийная крошка."""
    rng = np.random.default_rng(seed)

    # Крупные неровности укладки
    large = fbm(size, 4, 4, seed)
    # Зерно (основная текстура асфальта)
    grain = fbm(size, 64, 3, seed + 1)
    # Мелкая пыль
    dust = fbm(size, 256, 2, seed + 2)

    # --- Альбедо ---
    # База тёмно-серая, зерно даёт заметный контраст
    base = 0.070 + large * 0.018 + grain * 0.135 + dust * 0.055
    albedo = np.stack([base, base, base * 1.03], axis=-1)

    # Гравийная крошка: отдельные камешки, светлее фона
    stones = rng.random((size, size))
    stone_mask = stones > 0.905
    # Размер камешка — сглаживание маски даёт округлые пятна
    stone_h = stone_mask.astype(np.float64)
    for _ in range(2):
        stone_h = (
            np.roll(stone_h, 1, 0) + stone_h + np.roll(stone_h, -1, 0)
        ) / 3.0
        stone_h = (
            np.roll(stone_h, 1, 1) + stone_h + np.roll(stone_h, -1, 1)
        ) / 3.0
    bright = np.clip(stone_h * 3.4 - 0.30, 0, 1)
    stone_tint = rng.uniform(0.14, 0.34, (size, size))
    albedo += bright[..., None] * np.stack(
        [stone_tint, stone_tint * 0.97, stone_tint * 0.92], axis=-1
    )

    # Тёмные поры/раковины между камнями
    pores = rng.random((size, size)) > 0.982
    albedo[pores] *= 0.45

    # Трещины: изолинии крупного шума, тонкие и тёмные
    crack = np.abs(large - 0.52) < 0.0016
    albedo[crack] *= 0.35
    albedo = np.clip(albedo, 0, 1)

    # --- Шероховатость ---
    # Асфальт шершавый; смоляные участки и тёмные поры блестят сильнее
    rough = 0.66 + grain * 0.20 + dust * 0.08 - pores * 0.30 - bright * 0.12
    rough = np.clip(rough, 0.30, 0.98)
    rough_rgb = np.stack([rough, rough, rough], axis=-1)

    # --- Высота ---
    height = large * 0.25 + grain * 0.30 + dust * 0.12 + bright * 0.33

    return albedo, rough_rgb, height


def make_concrete(size: int, seed: int = 21) -> tuple[np.ndarray, np.ndarray, np.ndarray]:
    """Бетон для бордюров и отбойников."""
    rng = np.random.default_rng(seed)
    large = fbm(size, 5, 4, seed)
    mid = fbm(size, 40, 3, seed + 4)
    fine = fbm(size, 200, 2, seed + 8)
    pores = rng.random((size, size))

    height = large * 0.30 + mid * 0.32 + fine * 0.26 + (pores > 0.99) * 0.12

    base = 0.32 + large * 0.05 + mid * 0.06 + fine * 0.04
    albedo = np.stack([base * 1.03, base * 1.0, base * 0.94], axis=-1)

    holes = pores > 0.9935
    albedo[holes] *= 0.5

    # Вертикальные потёки грязи
    streak = (np.sin(np.linspace(0, math.pi * 2, size)) * 0.5 + 0.5)[:, None]
    stain = np.clip(large * 1.5 - 0.45, 0, 1) * streak
    albedo *= 1.0 - stain[..., None] * 0.18

    albedo = np.clip(albedo, 0, 1)
    rough = np.clip(0.78 + fine * 0.14 - holes * 0.12, 0.45, 0.99)
    rough_rgb = np.stack([rough, rough, rough], axis=-1)
    return albedo, rough_rgb, height


def make_grass(size: int, seed: int = 33) -> tuple[np.ndarray, np.ndarray, np.ndarray]:
    """Трава: пятна зелени, сухие проплешины, мелкая текстура травинок."""
    rng = np.random.default_rng(seed)
    patches = fbm(size, 6, 4, seed)       # крупные пятна
    clumps = fbm(size, 48, 3, seed + 1)  # кочки
    blades = fbm(size, 220, 2, seed + 2)  # травинки

    # Три оттенка: тёмная трава, светлая, сухая
    dark = np.array([0.055, 0.115, 0.030])
    light = np.array([0.16, 0.27, 0.075])
    dry = np.array([0.30, 0.26, 0.10])

    mix1 = np.clip(patches * 0.7 + clumps * 0.3, 0, 1)[..., None]
    albedo = dark + (light - dark) * mix1

    # Сухие пятна
    dry_mask = np.clip((patches - 0.62) * 3.2, 0, 1) * np.clip(clumps * 1.3, 0, 1)
    albedo = albedo * (1 - dry_mask[..., None]) + dry * dry_mask[..., None]

    # Травинки: мелкий контраст
    albedo *= 0.78 + blades[..., None] * 0.44
    albedo = np.clip(albedo, 0, 1)

    rough = np.clip(0.86 + blades * 0.10 - clumps * 0.05, 0.6, 1.0)
    rough_rgb = np.stack([rough, rough, rough], axis=-1)
    height = clumps * 0.5 + blades * 0.5
    return albedo, rough_rgb, height


def make_dirt(size: int, seed: int = 41) -> tuple[np.ndarray, np.ndarray, np.ndarray]:
    """Земля/гравий для обочин."""
    rng = np.random.default_rng(seed)
    large = fbm(size, 8, 4, seed)
    pebbles = rng.random((size, size))
    fine = fbm(size, 150, 2, seed + 1)

    base = 0.17 + large * 0.07 + fine * 0.05
    albedo = np.stack([base * 1.15, base * 1.0, base * 0.74], axis=-1)

    mask = pebbles > 0.94
    h = mask.astype(np.float64)
    for _ in range(2):
        h = (np.roll(h, 1, 0) + h + np.roll(h, -1, 0)) / 3.0
        h = (np.roll(h, 1, 1) + h + np.roll(h, -1, 1)) / 3.0
    bright = np.clip(h * 2.6 - 0.2, 0, 1)
    albedo += bright[..., None] * np.array([0.20, 0.19, 0.16])

    albedo = np.clip(albedo, 0, 1)
    rough = np.clip(0.88 + fine * 0.08 - bright * 0.15, 0.5, 1.0)
    return albedo, np.stack([rough] * 3, axis=-1), large * 0.3 + bright * 0.5 + fine * 0.2


def height_to_normal(height: np.ndarray, strength: float = 2.4) -> np.ndarray:
    """Карта высот в карту нормалей, бесшовно."""
    h = height.astype(np.float64)
    dx = (np.roll(h, -1, axis=1) - np.roll(h, 1, axis=1)) * strength
    dy = (np.roll(h, -1, axis=0) - np.roll(h, 1, axis=0)) * strength

    nx = -dx
    ny = -dy
    nz = np.ones_like(h)
    length = np.sqrt(nx * nx + ny * ny + nz * nz)
    nx /= length
    ny /= length
    nz /= length

    normal = np.stack([nx * 0.5 + 0.5, ny * 0.5 + 0.5, nz * 0.5 + 0.5], axis=-1)
    return np.clip(normal, 0, 1)


def save_srgb(arr: np.ndarray, path: str) -> None:
    data = (np.clip(arr, 0, 1) * 255).astype(np.uint8)
    Image.fromarray(data, mode="RGB").save(path, optimize=True)
    print(f"  {os.path.basename(path)}")


def save_linear(arr: np.ndarray, path: str) -> None:
    data = (np.clip(arr, 0, 1) * 255).astype(np.uint8)
    Image.fromarray(data, mode="RGB").save(path, optimize=True)
    print(f"  {os.path.basename(path)}  (linear)")


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--size", type=int, default=1024)
    parser.add_argument("--out", default="assets/textures")
    args = parser.parse_args()

    size = args.size
    os.makedirs(args.out, exist_ok=True)
    print(f"Генерация текстур {size}x{size} -> {args.out}")

    print("Асфальт:")
    a_albedo, a_rough, a_height = make_asphalt(size)
    save_srgb(a_albedo, os.path.join(args.out, "asphalt_albedo.png"))
    save_linear(a_rough, os.path.join(args.out, "asphalt_roughness.png"))
    save_linear(height_to_normal(a_height, 3.2), os.path.join(args.out, "asphalt_normal.png"))

    print("Бетон:")
    c_albedo, c_rough, c_height = make_concrete(size)
    save_srgb(c_albedo, os.path.join(args.out, "concrete_albedo.png"))
    save_linear(c_rough, os.path.join(args.out, "concrete_roughness.png"))
    save_linear(height_to_normal(c_height, 2.0), os.path.join(args.out, "concrete_normal.png"))

    print("Трава:")
    g_albedo, g_rough, g_height = make_grass(size)
    save_srgb(g_albedo, os.path.join(args.out, "grass_albedo.png"))
    save_linear(g_rough, os.path.join(args.out, "grass_roughness.png"))
    save_linear(height_to_normal(g_height, 1.8), os.path.join(args.out, "grass_normal.png"))

    print("Земля:")
    d_albedo, d_rough, d_height = make_dirt(size)
    save_srgb(d_albedo, os.path.join(args.out, "dirt_albedo.png"))
    save_linear(d_rough, os.path.join(args.out, "dirt_roughness.png"))
    save_linear(height_to_normal(d_height, 2.6), os.path.join(args.out, "dirt_normal.png"))

    print("Шум луж:")
    puddle = fbm(size, 5, 5, 77, gain=0.55)
    puddle = np.clip(puddle * 1.25 - 0.1, 0, 1)
    save_linear(np.stack([puddle] * 3, axis=-1), os.path.join(args.out, "puddle_noise.png"))

    print("Готово.")


if __name__ == "__main__":
    main()
