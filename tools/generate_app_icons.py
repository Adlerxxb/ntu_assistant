"""生成「通大课表」Android 启动图标（含自适应图标前景）。

设计：蓝色渐变底 + 白色日历页 + 橙色日历头 + 蓝色「今天」高亮格。
输出：
  android/app/src/main/res/mipmap-*/ic_launcher.png            (传统图标 48~192)
  android/app/src/main/res/mipmap-*/ic_launcher_foreground.png (自适应前景 108dp)
  docs/screenshots/app_icon.png                                 (512，供文档/商店预览)

用法：python tools/generate_app_icons.py
"""

import os
from PIL import Image, ImageDraw

# tools/ 的上一级就是项目根
APP = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RES = os.path.join(APP, "android", "app", "src", "main", "res")
DOCS = os.path.join(APP, "docs", "screenshots")

BLUE_TOP = (61, 116, 255)
BLUE_BOTTOM = (23, 70, 200)
ACCENT = (255, 159, 67)      # 日历头：橙
TODAY = (47, 107, 255)       # 今天高亮：蓝
GRID = (222, 229, 242)       # 网格线
WHITE = (255, 255, 255)


def rounded_rect(draw, box, radius, fill):
    draw.rounded_rectangle(box, radius=radius, fill=fill)


def vertical_gradient(size, top, bottom):
    img = Image.new("RGB", (size, size), top)
    px = img.load()
    for y in range(size):
        t = y / max(size - 1, 1)
        color = tuple(round(top[i] + (bottom[i] - top[i]) * t) for i in range(3))
        for x in range(size):
            px[x, y] = color
    return img


def draw_motif(canvas, size, cx, cy, motif):
    """在 canvas 中心 (cx, cy) 画日历，外接盒边长 motif。"""
    d = ImageDraw.Draw(canvas)
    left = cx - motif / 2
    top = cy - motif / 2
    right = cx + motif / 2
    bottom = cy + motif / 2

    page_w = motif * 0.92
    page_h = motif * 0.84
    px0 = cx - page_w / 2
    px1 = cx + page_w / 2
    py0 = cy - page_h / 2 + motif * 0.03
    py1 = py0 + page_h
    radius = motif * 0.09

    # 圆环（日历装订孔），画在页面后面
    ring_w = motif * 0.045
    ring_h = motif * 0.10
    for fx in (0.30, 0.70):
        rcx = px0 + page_w * fx
        rounded_rect(d, (rcx - ring_w / 2, py0 - ring_h * 0.55,
                         rcx + ring_w / 2, py0 + ring_h * 0.55),
                     ring_w / 2, WHITE)

    # 页面
    rounded_rect(d, (px0, py0, px1, py1), radius, WHITE)

    # 日历头（橙色，只保留上方圆角）
    header_h = page_h * 0.26
    d.rounded_rectangle((px0, py0, px1, py0 + header_h + radius),
                        radius=radius, fill=ACCENT)
    d.rectangle((px0, py0 + header_h, px1, py0 + header_h + radius), fill=WHITE)
    # 重画页面主体白色，避免橙色溢出到主体
    rounded_rect(d, (px0, py0 + header_h, px1, py1), radius, WHITE)

    # 网格：3 列 × 3 行（更像课表/日历）
    inner_left = px0 + page_w * 0.12
    inner_right = px1 - page_w * 0.12
    grid_top = py0 + header_h + page_h * 0.10
    grid_bottom = py1 - page_h * 0.09
    cols, rows = 3, 3
    cell_w = (inner_right - inner_left) / cols
    cell_h = (grid_bottom - grid_top) / rows
    line_w = max(2, round(motif * 0.010))

    for c in range(1, cols):
        x = inner_left + cell_w * c
        d.rectangle((x - line_w / 2, grid_top, x + line_w / 2, grid_bottom), fill=GRID)
    for r in range(1, rows):
        y = grid_top + cell_h * r
        d.rectangle((inner_left, y - line_w / 2, inner_right, y + line_w / 2), fill=GRID)

    # 「今天」高亮：中间一行、第二列
    pad_x = cell_w * 0.14
    pad_y = cell_h * 0.14
    hx0 = inner_left + cell_w * 1 + pad_x
    hx1 = inner_left + cell_w * 2 - pad_x
    hy0 = grid_top + cell_h * 1 + pad_y
    hy1 = grid_top + cell_h * 2 - pad_y
    rounded_rect(d, (hx0, hy0, hx1, hy1), cell_w * 0.16, TODAY)


def legacy_icon(size):
    img = vertical_gradient(size, BLUE_TOP, BLUE_BOTTOM).convert("RGBA")
    draw_motif(img, size, size / 2, size / 2, size * 0.60)
    return img


def adaptive_foreground(size):
    img = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    # 自适应图标安全区：中心 66/108 直径内可见，主体控制在 0.60 以内
    draw_motif(img, size, size / 2, size / 2, size * 0.58)
    return img


LEGACY_SIZES = {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192}
FOREGROUND_SIZES = {"mdpi": 108, "hdpi": 162, "xhdpi": 216, "xxhdpi": 324, "xxxhdpi": 432}


def ensure_dir(path):
    os.makedirs(path, exist_ok=True)


def main():
    for bucket, px in LEGACY_SIZES.items():
        folder = os.path.join(RES, f"mipmap-{bucket}")
        ensure_dir(folder)
        legacy_icon(px).convert("RGB").save(os.path.join(folder, "ic_launcher.png"), "PNG")
        print(f"mipmap-{bucket}/ic_launcher.png  {px}x{px}")

    for bucket, px in FOREGROUND_SIZES.items():
        folder = os.path.join(RES, f"mipmap-{bucket}")
        ensure_dir(folder)
        adaptive_foreground(px).save(os.path.join(folder, "ic_launcher_foreground.png"), "PNG")
        print(f"mipmap-{bucket}/ic_launcher_foreground.png  {px}x{px}")

    # 自适应图标描述（API 26+）
    anydpi = os.path.join(RES, "mipmap-anydpi-v26")
    ensure_dir(anydpi)
    adaptive_xml = """<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@color/ic_launcher_background" />
    <foreground android:drawable="@mipmap/ic_launcher_foreground" />
</adaptive-icon>
"""
    for name in ("ic_launcher.xml", "ic_launcher_round.xml"):
        with open(os.path.join(anydpi, name), "w", encoding="utf-8") as f:
            f.write(adaptive_xml)
        print(f"mipmap-anydpi-v26/{name}")

    values = os.path.join(RES, "values")
    ensure_dir(values)
    colors_path = os.path.join(values, "colors.xml")
    existing = ""
    if os.path.exists(colors_path):
        with open(colors_path, "r", encoding="utf-8") as f:
            existing = f.read()
    if "ic_launcher_background" not in existing:
        colors_xml = """<?xml version="1.0" encoding="utf-8"?>
<resources>
    <!-- 应用图标（自适应图标）背景色，与图标渐变主色一致 -->
    <color name="ic_launcher_background">#2F6BFF</color>
</resources>
"""
        with open(colors_path, "w", encoding="utf-8") as f:
            f.write(colors_xml)
        print("values/colors.xml")

    ensure_dir(DOCS)
    legacy_icon(512).convert("RGB").save(os.path.join(DOCS, "app_icon.png"), "PNG")
    print("docs/screenshots/app_icon.png  512x512")

    # 启动图中间的 logo（透明底，浅色启动背景上显示白色日历页）
    nodpi = os.path.join(RES, "drawable-nodpi")
    ensure_dir(nodpi)
    adaptive_foreground(288).save(os.path.join(nodpi, "launch_logo.png"), "PNG")
    print("drawable-nodpi/launch_logo.png  288x288")


if __name__ == "__main__":
    main()
