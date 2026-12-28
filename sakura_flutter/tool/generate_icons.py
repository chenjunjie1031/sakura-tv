#!/usr/bin/env python3
"""
樱花TV (SakuraTV) 三端高精度应用图标生成器
输出:
  - assets/icon/app_icon.png (1024x1024 RGB)
  - assets/icon/app_icon_foreground.png (1024x1024 RGBA)
  - iOS: ios/Runner/Assets.xcassets/AppIcon.appiconset/*.png (15 尺寸, 无 Alpha)
         ios/Runner/Assets.xcassets/LaunchImage.imageset/LaunchImage*.png
  - Android: mipmap-{mdpi..xxxhdpi}/ic_launcher.png & ic_launcher_foreground.png
             mipmap-anydpi-v26/ic_launcher.xml & ic_launcher_round.xml
             drawable-xxhdpi/launch_logo.png
  - Windows: windows/runner/resources/app_icon.ico (16..256 多尺寸圆角真彩)
"""
import math
from pathlib import Path
from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parent.parent


def lerp(a: float, b: float, t: float) -> float:
    return a + (b - a) * t


def lerp_color(c1: tuple[int, int, int], c2: tuple[int, int, int], t: float) -> tuple[int, int, int]:
    t = max(0.0, min(1.0, t))
    return (
        int(round(lerp(c1[0], c2[0], t))),
        int(round(lerp(c1[1], c2[1], t))),
        int(round(lerp(c1[2], c2[2], t))),
    )


def build_background(size: int) -> Image.Image:
    """深空暗夜渐变背景 + 中心樱花粉微光晕"""
    # 在较小网格渲染平滑渐变再 bicubic 放大，速度快且零色带
    grid = 256
    bg = Image.new("RGB", (grid, grid))
    px = bg.load()
    c_tl = (26, 28, 44)      # #1A1C2C
    c_br = (11, 12, 18)      # #0B0C12
    c_glow = (251, 114, 153) # #FB7299
    c_glow2 = (165, 48, 128) # 紫红过渡

    for y in range(grid):
        ny = y / (grid - 1)
        for x in range(grid):
            nx = x / (grid - 1)
            diag = (nx * 0.55 + ny * 0.45)
            r, g, b = lerp_color(c_tl, c_br, diag)

            # 中心柔和樱花光晕
            dx = nx - 0.5
            dy = ny - 0.5
            dist = math.hypot(dx, dy)
            glow = math.exp(-(dist * dist) / (2 * 0.27 * 0.27)) * 0.30
            # 左上角微冷青高光点缀
            d_tl = math.hypot(nx - 0.16, ny - 0.14)
            cool = math.exp(-(d_tl * d_tl) / (2 * 0.25 * 0.25)) * 0.08
            # 边缘暗角
            vignette = max(0.0, (dist - 0.48) * 0.45)

            gc = lerp_color(c_glow, c_glow2, min(1.0, dist * 2.2))
            r = int(max(0, min(255, r * (1.0 - vignette) + gc[0] * glow + 70 * cool)))
            g = int(max(0, min(255, g * (1.0 - vignette) + gc[1] * glow + 95 * cool)))
            b = int(max(0, min(255, b * (1.0 - vignette) + gc[2] * glow + 160 * cool)))
            px[x, y] = (r, g, b)

    return bg.resize((size, size), Image.Resampling.BICUBIC).convert("RGBA")


def cubic_bezier(p0, p1, p2, p3, steps: int = 36) -> list[tuple[float, float]]:
    pts = []
    for i in range(steps + 1):
        t = i / steps
        mt = 1.0 - t
        x = (mt**3) * p0[0] + 3 * (mt**2) * t * p1[0] + 3 * mt * (t**2) * p2[0] + (t**3) * p3[0]
        y = (mt**3) * p0[1] + 3 * (mt**2) * t * p1[1] + 3 * mt * (t**2) * p2[1] + (t**3) * p3[1]
        pts.append((x, y))
    return pts


def petal_polygon(cx: float, cy: float, angle_rad: float, inner_r: float, length: float, half_width: float) -> list[tuple[float, float]]:
    """
    使用光滑三次贝塞尔曲线生成饱满圆润的经典五瓣樱花花瓣（双圆弧瓣尖 + 柔滑樱花缺口）。
    局部坐标系: u 沿花瓣向外, v 垂直花瓣
    """
    u0 = inner_r
    u_tip = inner_r + length
    u_notch = u_tip - length * 0.115
    w = half_width

    # 1) 右下根部 -> 右侧饱满外缘 -> 瓣尖右圆弧最高点
    seg1 = cubic_bezier(
        (u0, w * 0.08),
        (u0 + length * 0.28, w * 1.18),
        (u0 + length * 0.86, w * 1.16),
        (u_tip, w * 0.34),
        steps=40,
    )
    # 2) 瓣尖右圆弧 -> 平滑圆润转折入中心樱花 V 缺口
    seg2 = cubic_bezier(
        (u_tip, w * 0.34),
        (u_tip + length * 0.02, w * 0.14),
        (u_notch + length * 0.055, w * 0.06),
        (u_notch, 0.0),
        steps=20,
    )
    # 3) 中心樱花缺口 -> 瓣尖左圆弧
    seg3 = cubic_bezier(
        (u_notch, 0.0),
        (u_notch + length * 0.055, -w * 0.06),
        (u_tip + length * 0.02, -w * 0.14),
        (u_tip, -w * 0.34),
        steps=20,
    )
    # 4) 瓣尖左圆弧 -> 左侧饱满外缘 -> 回根部
    seg4 = cubic_bezier(
        (u_tip, -w * 0.34),
        (u0 + length * 0.86, -w * 1.16),
        (u0 + length * 0.28, -w * 1.18),
        (u0, -w * 0.08),
        steps=40,
    )

    pts_local = seg1 + seg2[1:] + seg3[1:] + seg4[1:]
    cos_a = math.cos(angle_rad)
    sin_a = math.sin(angle_rad)
    return [
        (cx + u * cos_a - v * sin_a, cy + u * sin_a + v * cos_a)
        for (u, v) in pts_local
    ]


def rounded_play_polygon(cx: float, cy: float, radius: float, corner_r: float) -> list[tuple[float, float]]:
    """生成带圆角的等边右指播放三角形"""
    # 视觉重心微向右偏移，看起来完全居中
    ox = cx + radius * 0.09
    oy = cy
    angles = [0.0, 2.0 * math.pi / 3.0, 4.0 * math.pi / 3.0]
    verts = [(ox + radius * math.cos(a), oy + radius * math.sin(a)) for a in angles]

    pts: list[tuple[float, float]] = []
    for idx in range(3):
        p_prev = verts[(idx - 1) % 3]
        p_curr = verts[idx]
        p_next = verts[(idx + 1) % 3]

        v1x, v1y = p_prev[0] - p_curr[0], p_prev[1] - p_curr[1]
        v2x, v2y = p_next[0] - p_curr[0], p_next[1] - p_curr[1]
        l1 = math.hypot(v1x, v1y)
        l2 = math.hypot(v2x, v2y)
        u1x, u1y = v1x / l1, v1y / l1
        u2x, u2y = v2x / l2, v2y / l2

        # 顶角 60°, 圆角切点距离 d = r / tan(30°) = r * sqrt(3)
        d = corner_r * math.sqrt(3.0)
        p1 = (p_curr[0] + u1x * d, p_curr[1] + u1y * d)
        p2 = (p_curr[0] + u2x * d, p_curr[1] + u2y * d)

        # 二次贝塞尔曲线近似光滑圆角
        arc_steps = 18
        for s in range(arc_steps + 1):
            t = s / arc_steps
            mt = 1.0 - t
            x = mt * mt * p1[0] + 2 * mt * t * p_curr[0] + t * t * p2[0]
            y = mt * mt * p1[1] + 2 * mt * t * p_curr[1] + t * t * p2[1]
            pts.append((x, y))
    return pts


def build_petal_gradient(size: int) -> Image.Image:
    """全画布径向渐变：中心洋红深粉 -> 中部樱花粉 -> 外缘嫩粉高光"""
    grid = 256
    img = Image.new("RGB", (grid, grid))
    px = img.load()
    c_inner = (224, 42, 108)   # #E02A6C
    c_mid = (251, 114, 153)    # #FB7299
    c_outer = (255, 194, 214)  # #FFC2D6

    for y in range(grid):
        ny = (y / (grid - 1)) - 0.5
        for x in range(grid):
            nx = (x / (grid - 1)) - 0.5
            r = math.hypot(nx, ny) / 0.42
            # 略加一点左上受光感
            light = max(0.0, (-nx - ny) * 0.25)
            t = min(1.0, max(0.0, r + light * 0.5))
            if t < 0.55:
                col = lerp_color(c_inner, c_mid, t / 0.55)
            else:
                col = lerp_color(c_mid, c_outer, (t - 0.55) / 0.45)
            px[x, y] = col
    return img.resize((size, size), Image.Resampling.BICUBIC).convert("RGBA")


def build_emblem_layer(size: int, scale: float = 1.0) -> Image.Image:
    """绘制透明底前景徽标：五瓣樱花 + 玻璃花心圆环 + 纯白圆角播放键"""
    layer = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    cx = cy = size / 2.0
    unit = size * scale

    petal_grad = build_petal_gradient(size)

    # 1. 先绘制 5 片花瓣的柔和粉红投影层
    shadow_mask = Image.new("L", (size, size), 0)
    sd = ImageDraw.Draw(shadow_mask)
    inner_r = unit * 0.055
    petal_len = unit * 0.340
    petal_hw = unit * 0.138

    for i in range(5):
        angle = -math.pi / 2.0 + i * (2.0 * math.pi / 5.0)
        poly = petal_polygon(cx, cy + unit * 0.015, angle, inner_r, petal_len, petal_hw)
        sd.polygon(poly, fill=215)

    shadow_blur = shadow_mask.filter(ImageFilter.GaussianBlur(radius=unit * 0.035))
    shadow_layer = Image.new("RGBA", (size, size), (12, 4, 16, 0))
    shadow_layer.putalpha(shadow_blur)
    layer = Image.alpha_composite(layer, shadow_layer)

    # 2. 逐瓣叠加带轻微阴影隔离的渐变花瓣（形成自然叠层立体感）
    for i in range(5):
        angle = -math.pi / 2.0 + i * (2.0 * math.pi / 5.0)
        poly = petal_polygon(cx, cy, angle, inner_r, petal_len, petal_hw)

        # 花瓣微暗底边，增强瓣与瓣之间的层次感
        rim_mask = Image.new("L", (size, size), 0)
        ImageDraw.Draw(rim_mask).polygon(poly, fill=110)
        rim_blur = rim_mask.filter(ImageFilter.GaussianBlur(radius=unit * 0.008))
        rim_layer = Image.new("RGBA", (size, size), (120, 14, 58, 0))
        rim_layer.putalpha(rim_blur)
        layer = Image.alpha_composite(layer, rim_layer)

        # 实体花瓣
        mask = Image.new("L", (size, size), 0)
        ImageDraw.Draw(mask).polygon(poly, fill=255)
        petal_img = Image.new("RGBA", (size, size), (0, 0, 0, 0))
        petal_img.paste(petal_grad, (0, 0), mask)

        # 花瓣内侧高光筋线（极简现代风）
        hl = Image.new("RGBA", (size, size), (0, 0, 0, 0))
        hld = ImageDraw.Draw(hl)
        p_start = (
            cx + math.cos(angle) * (inner_r + petal_len * 0.34),
            cy + math.sin(angle) * (inner_r + petal_len * 0.34),
        )
        p_end = (
            cx + math.cos(angle) * (inner_r + petal_len * 0.72),
            cy + math.sin(angle) * (inner_r + petal_len * 0.72),
        )
        hld.line([p_start, p_end], fill=(255, 240, 246, 75), width=max(2, int(unit * 0.011)))
        hl = hl.filter(ImageFilter.GaussianBlur(radius=unit * 0.008))
        petal_img = Image.alpha_composite(petal_img, Image.composite(hl, Image.new("RGBA", (size, size), (0, 0, 0, 0)), mask))

        layer = Image.alpha_composite(layer, petal_img)

    # 3. 花心深色玻璃底托 + 霓虹描边
    core_r = unit * 0.168
    core_shadow = Image.new("L", (size, size), 0)
    ImageDraw.Draw(core_shadow).ellipse(
        [cx - core_r * 1.08, cy - core_r * 1.08 + unit * 0.012, cx + core_r * 1.08, cy + core_r * 1.08 + unit * 0.012],
        fill=180,
    )
    core_shadow = core_shadow.filter(ImageFilter.GaussianBlur(radius=unit * 0.022))
    cs_layer = Image.new("RGBA", (size, size), (15, 5, 22, 0))
    cs_layer.putalpha(core_shadow)
    layer = Image.alpha_composite(layer, cs_layer)

    core_layer = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    cd = ImageDraw.Draw(core_layer)
    # 外圈粉白高光环
    cd.ellipse(
        [cx - core_r, cy - core_r, cx + core_r, cy + core_r],
        fill=(22, 23, 35, 246),
        outline=(255, 198, 218, 210),
        width=max(2, int(unit * 0.014)),
    )
    # 内部柔光层次
    inner_glow_r = core_r * 0.88
    cd.ellipse(
        [cx - inner_glow_r, cy - inner_glow_r, cx + inner_glow_r, cy + inner_glow_r],
        fill=(28, 30, 46, 235),
    )
    layer = Image.alpha_composite(layer, core_layer)

    # 4. 居中圆角纯白播放三角形 + 柔光
    tri_poly = rounded_play_polygon(cx, cy, radius=unit * 0.095, corner_r=unit * 0.018)
    play_glow = Image.new("L", (size, size), 0)
    ImageDraw.Draw(play_glow).polygon(tri_poly, fill=170)
    play_glow = play_glow.filter(ImageFilter.GaussianBlur(radius=unit * 0.018))
    pg_layer = Image.new("RGBA", (size, size), (255, 148, 184, 0))
    pg_layer.putalpha(play_glow)
    layer = Image.alpha_composite(layer, pg_layer)

    play_layer = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    ImageDraw.Draw(play_layer).polygon(tri_poly, fill=(255, 255, 255, 255))
    layer = Image.alpha_composite(layer, play_layer)

    return layer


def apply_rounded_rect_mask(img: Image.Image, radius_ratio: float = 0.22) -> Image.Image:
    """为桌面端 / 传统图标生成圆角透明底 PNG"""
    w, h = img.size
    mask = Image.new("L", (w, h), 0)
    r = int(round(min(w, h) * radius_ratio))
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, w - 1, h - 1], radius=r, fill=255)
    out = img.convert("RGBA")
    out.putalpha(mask)
    return out


def main() -> None:
    print("Rendering 2048x2048 supersampled master artwork...")
    master_size = 2048

    # 全出血主图标（用于 iOS AppIcon + Android Adaptive 背景融合 + 基础素材）
    bg = build_background(master_size)
    emblem_full = build_emblem_layer(master_size, scale=0.96)
    master_full = Image.alpha_composite(bg, emblem_full).convert("RGB")
    icon_1024 = master_full.resize((1024, 1024), Image.Resampling.LANCZOS)

    # Android Adaptive 前景层（徽标缩小至安全区内 0.68 比例，防圆形/水滴裁切）
    emblem_adaptive = build_emblem_layer(master_size, scale=0.68)
    fg_1024 = emblem_adaptive.resize((1024, 1024), Image.Resampling.LANCZOS)

    # 保存原始素材
    icon_dir = ROOT / "assets" / "icon"
    icon_dir.mkdir(parents=True, exist_ok=True)
    icon_1024.save(icon_dir / "app_icon.png", format="PNG", optimize=True)
    fg_1024.save(icon_dir / "app_icon_foreground.png", format="PNG", optimize=True)
    print(f"Saved master icons to {icon_dir}")

    # 1. iOS 全套 15 尺寸 AppIcon (严格无 Alpha RGB PNG)
    ios_icon_dir = ROOT / "ios" / "Runner" / "Assets.xcassets" / "AppIcon.appiconset"
    ios_specs = [
        ("Icon-App-20x20@1x.png", 20),
        ("Icon-App-20x20@2x.png", 40),
        ("Icon-App-20x20@3x.png", 60),
        ("Icon-App-29x29@1x.png", 29),
        ("Icon-App-29x29@2x.png", 58),
        ("Icon-App-29x29@3x.png", 87),
        ("Icon-App-40x40@1x.png", 40),
        ("Icon-App-40x40@2x.png", 80),
        ("Icon-App-40x40@3x.png", 120),
        ("Icon-App-60x60@2x.png", 120),
        ("Icon-App-60x60@3x.png", 180),
        ("Icon-App-76x76@1x.png", 76),
        ("Icon-App-76x76@2x.png", 152),
        ("Icon-App-83.5x83.5@2x.png", 167),
        ("Icon-App-1024x1024@1x.png", 1024),
    ]
    for fname, px in ios_specs:
        resized = master_full.resize((px, px), Image.Resampling.LANCZOS).convert("RGB")
        resized.save(ios_icon_dir / fname, format="PNG", optimize=True)
    print(f"Generated {len(ios_specs)} iOS AppIcon files.")

    # iOS LaunchImage (暗黑启动页居中圆角图标)
    ios_launch_dir = ROOT / "ios" / "Runner" / "Assets.xcassets" / "LaunchImage.imageset"
    rounded_master = apply_rounded_rect_mask(master_full, radius_ratio=0.225)
    for fname, px in [
        ("LaunchImage.png", 112),
        ("LaunchImage@2x.png", 224),
        ("LaunchImage@3x.png", 336),
    ]:
        rounded_master.resize((px, px), Image.Resampling.LANCZOS).save(
            ios_launch_dir / fname, format="PNG", optimize=True
        )
    print("Generated iOS LaunchImage assets.")

    # 2. Android 全套 mipmap + Adaptive Icon + Launch Logo
    android_res = ROOT / "android" / "app" / "src" / "main" / "res"
    android_legacy_sizes = {
        "mipmap-mdpi": 48,
        "mipmap-hdpi": 72,
        "mipmap-xhdpi": 96,
        "mipmap-xxhdpi": 144,
        "mipmap-xxxhdpi": 192,
    }
    android_fg_sizes = {
        "mipmap-mdpi": 108,
        "mipmap-hdpi": 162,
        "mipmap-xhdpi": 216,
        "mipmap-xxhdpi": 324,
        "mipmap-xxxhdpi": 432,
    }
    for folder, px in android_legacy_sizes.items():
        d = android_res / folder
        d.mkdir(parents=True, exist_ok=True)
        rounded_master.resize((px, px), Image.Resampling.LANCZOS).save(
            d / "ic_launcher.png", format="PNG", optimize=True
        )
    for folder, px in android_fg_sizes.items():
        d = android_res / folder
        d.mkdir(parents=True, exist_ok=True)
        emblem_adaptive.resize((px, px), Image.Resampling.LANCZOS).save(
            d / "ic_launcher_foreground.png", format="PNG", optimize=True
        )

    # Android 启动页居中 logo
    d_launch = android_res / "drawable-xxhdpi"
    d_launch.mkdir(parents=True, exist_ok=True)
    rounded_master.resize((220, 220), Image.Resampling.LANCZOS).save(
        d_launch / "launch_logo.png", format="PNG", optimize=True
    )
    print("Generated Android mipmap + adaptive foreground + launch logo.")

    # 3. Windows 多尺寸真彩 .ico
    win_ico_path = ROOT / "windows" / "runner" / "resources" / "app_icon.ico"
    win_sizes = [(16, 16), (24, 24), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)]
    win_base = apply_rounded_rect_mask(master_full, radius_ratio=0.22)
    win_base.save(win_ico_path, format="ICO", sizes=win_sizes)
    print(f"Generated Windows multi-res ICO: {win_ico_path}")


if __name__ == "__main__":
    main()
