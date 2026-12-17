#!/usr/bin/env python3
"""生成 GitDnsVPN 的 1024x1024 App 图标（深色 + 渐变盾牌 + G / DNS 字样）。"""
import math
import os

from PIL import Image, ImageDraw, ImageFilter, ImageFont

S = 2048  # 2x 超采样
OUT = 1024

FONT_BOLD = "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf"
FONT_REG = "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf"


def lerp(a, b, t):
    return int(round(a + (b - a) * t))


def make_background(size):
    img = Image.new("RGB", (size, size), (10, 13, 18))
    px = img.load()
    for y in range(size):
        t = y / size
        # 顶部 #101823 -> 底部 #05070A
        r = lerp(16, 5, t)
        g = lerp(24, 7, t)
        b = lerp(35, 10, t)
        for x in range(size):
            px[x, y] = (r, g, b)
    # 中心柔光
    glow = Image.new("RGB", (size, size), (0, 0, 0))
    gd = ImageDraw.Draw(glow)
    gd.ellipse([size * 0.12, size * 0.05, size * 0.88, size * 0.80], fill=(20, 60, 40))
    glow = glow.filter(ImageFilter.GaussianBlur(size // 6))
    img = Image.blend(img, Image.blend(img, glow, 0.0), 0.0)
    px = img.load()
    gpx = glow.load()
    for y in range(0, size, 4):
        for x in range(0, size, 4):
            r0, g0, b0 = px[x, y]
            gr, gg, gb = gpx[x, y]
            nr, ng, nb = min(255, r0 + gr // 2), min(255, g0 + gg // 2), min(255, b0 + gb // 2)
            for dy in range(4):
                for dx in range(4):
                    if x + dx < size and y + dy < size:
                        px[x + dx, y + dy] = (nr, ng, nb)
    return img


def shield_points(cx, cy, w, h, steps=80):
    """盾牌轮廓：顶部微拱，底部椭圆弧收尖。"""
    pts = []
    top_y = cy - h * 0.46
    shoulder_y = cy - h * 0.02
    # 顶部微拱（左 -> 右）
    for i in range(steps + 1):
        t = i / steps
        x = cx - w + 2 * w * t
        y = top_y - h * 0.045 * math.sin(math.pi * t)
        pts.append((x, y))
    # 右侧竖直向下到肩部
    steps_side = 24
    for i in range(1, steps_side + 1):
        t = i / steps_side
        pts.append((cx + w, top_y + (shoulder_y - top_y) * t))
    # 右下弧线到尖部
    for i in range(1, steps + 1):
        t = i / steps
        ang = t * math.pi / 2
        pts.append((cx + w * math.cos(ang), shoulder_y + h * 0.50 * math.sin(ang)))
    # 左下弧线
    for i in range(1, steps + 1):
        t = i / steps
        ang = math.pi / 2 - t * math.pi / 2
        pts.append((cx - w * math.cos(ang), shoulder_y + h * 0.50 * math.sin(ang)))
    # 左侧竖直回到顶部
    for i in range(1, steps_side + 1):
        t = i / steps_side
        pts.append((cx - w, shoulder_y + (top_y - shoulder_y) * t))
    return pts


def vertical_gradient(size, top_color, bottom_color):
    img = Image.new("RGB", (size, size), top_color)
    px = img.load()
    for y in range(size):
        t = y / size
        c = (lerp(top_color[0], bottom_color[0], t),
             lerp(top_color[1], bottom_color[1], t),
             lerp(top_color[2], bottom_color[2], t))
        for x in range(size):
            px[x, y] = c
    return img


def main():
    bg = make_background(S)

    cx, cy = S / 2, S / 2 + S * 0.01
    w = S * 0.285
    h = S * 0.60
    pts = shield_points(cx, cy, w, h)

    # 盾牌外发光
    glow_mask = Image.new("L", (S, S), 0)
    ImageDraw.Draw(glow_mask).polygon(pts, fill=255)
    glow_blur = glow_mask.filter(ImageFilter.GaussianBlur(S * 0.035))
    glow_layer = Image.new("RGB", (S, S), (46, 160, 67))
    bg = Image.composite(glow_layer, bg, glow_blur.point(lambda v: int(v * 0.55)))

    # 盾牌渐变（绿色 -> 蓝色）
    grad = vertical_gradient(S, (46, 190, 96), (20, 90, 210))
    mask = Image.new("L", (S, S), 0)
    ImageDraw.Draw(mask).polygon(pts, fill=255)
    img = Image.composite(grad, bg, mask)

    draw = ImageDraw.Draw(img)
    # 盾牌内描边
    draw.line(pts + [pts[0]], fill=(235, 245, 255), width=int(S * 0.012), joint="curve")

    # 文字：G 与 DNS
    f_g = ImageFont.truetype(FONT_BOLD, int(S * 0.30))
    f_dns = ImageFont.truetype(FONT_BOLD, int(S * 0.075))

    g_text = "G"
    # 以盾牌中心略偏上放置 G
    gb = draw.textbbox((0, 0), g_text, font=f_g)
    gw, gh = gb[2] - gb[0], gb[3] - gb[1]
    gx = cx - gw / 2 - gb[0]
    gy = cy - h * 0.20 - gh / 2 - gb[1]
    draw.text((gx + S * 0.004, gy + S * 0.004), g_text, font=f_g, fill=(5, 20, 15))
    draw.text((gx, gy), g_text, font=f_g, fill=(255, 255, 255))

    dns = "D N S"
    db = draw.textbbox((0, 0), dns, font=f_dns)
    dw = db[2] - db[0]
    dx = cx - dw / 2 - db[0]
    dy = cy + h * 0.16 - db[3] / 2
    draw.text((dx, dy), dns, font=f_dns, fill=(230, 250, 235))

    # 盾牌下方三条"信号弧线"，暗示 DNS / 隧道
    arc_layer = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    ad = ImageDraw.Draw(arc_layer)

    # 输出
    final = img.resize((OUT, OUT), Image.LANCZOS)
    out_dir = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "Resources", "Assets.xcassets", "AppIcon.appiconset")
    out_path = os.path.join(out_dir, "icon-1024.png")
    os.makedirs(out_dir, exist_ok=True)
    final.save(out_path, "PNG")
    print("saved", os.path.normpath(out_path), final.size, os.path.getsize(out_path), "bytes")


if __name__ == "__main__":
    main()