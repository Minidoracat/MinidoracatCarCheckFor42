# -*- coding: utf-8 -*-
"""畫遊戲裡用的小圖（64x64，畫面上約 28x28），直接寫進 MOD/ 的 media/ui/。

    uv run --with pillow scripts/make_icons.py

門、後車廂、引擎蓋、車燈是方牌，窗是圓牌；指向門的尖角由 Icons.lua 畫，底色要和那邊的 RED／YELLOW／BLUE 相同。
"""
import math
from pathlib import Path

from PIL import Image, ImageDraw

OUT = Path(__file__).resolve().parents[1] / "MOD/MinidoracatCarCheckFor42/Contents/mods/MinidoracatCarCheckFor42/42/media/ui/MinidoracatCarCheck"
S = 8  # 先放大畫再縮，邊緣才平順
DARK, WHITE = (24, 20, 18, 255), (255, 255, 255, 255)
RED, YELLOW, BLUE = (232, 62, 28, 255), (255, 200, 30, 255), (31, 102, 219, 255)


def sc(pts):
    return [(x * S, y * S) for x, y in pts]


def badge(bg, round_=False):
    im = Image.new("RGBA", (64 * S, 64 * S), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    for pad, color in ((0, DARK), (4, bg)):
        d.rounded_rectangle([pad * S, pad * S, (64 - pad) * S, (64 - pad) * S], (32 - pad if round_ else 14) * S, fill=color)
    return im, d


def door(d, ink, hole):
    d.polygon(sc([(14, 30), (28, 11), (50, 11), (50, 53), (14, 53)]), fill=ink)
    d.polygon(sc([(20, 30), (30, 16), (45, 16), (45, 30)]), fill=hole)
    d.rectangle([37 * S, 36 * S, 46 * S, 40 * S], fill=hole)


def hood(d, ink, hole):  # 車頭側面、朝左，引擎蓋往上掀。車身切到牌子右緣
    d.polygon(sc([(9, 52), (9, 41), (13, 38), (34, 36), (43, 21), (57, 21), (57, 52)]), fill=ink)
    d.polygon(sc([(41, 35), (47, 25), (57, 25), (57, 35)]), fill=hole)
    d.ellipse([14 * S, 41 * S, 34 * S, 61 * S], fill=hole)
    d.ellipse([17.5 * S, 44.5 * S, 30.5 * S, 57.5 * S], fill=ink)
    d.polygon(sc([(33, 32), (36, 26), (17, 9), (10, 11), (11, 15)]), fill=ink)


def gear(d, ink, hole):  # 八個齒，外緣略窄
    d.ellipse([16 * S, 16 * S, 48 * S, 48 * S], fill=ink)
    for i in range(8):
        x, y = math.cos(i * math.pi / 4), math.sin(i * math.pi / 4)
        d.polygon(sc([(32 + x * r - y * w, 32 + y * r + x * w) for r, w in ((9.6, 4.11), (22, 3.37), (22, -3.37), (9.6, -4.11))]), fill=ink)
    d.ellipse([25 * S, 25 * S, 39 * S, 39 * S], fill=hole)


def save(im, name):
    im.resize((64, 64), Image.LANCZOS).save(OUT / f"{name}.png")


OUT.mkdir(parents=True, exist_ok=True)

red, d = badge(RED)
door(d, WHITE, RED)
save(red, "open")

im, d = badge(YELLOW)
door(d, DARK, YELLOW)
save(im, "rear")

im, d = badge(YELLOW)
hood(d, DARK, YELLOW)
save(im, "hood")

im, d = badge(BLUE)  # 儀表板的車燈符號
d.pieslice([10 * S, 14 * S, 54 * S, 50 * S], -90, 90, fill=WHITE)
for y in (19, 32, 45):
    d.rounded_rectangle([10 * S, (y - 3) * S, 27 * S, (y + 3) * S], 3 * S, fill=WHITE)
save(im, "lamp")

im, d = badge(YELLOW, True)  # 碎玻璃
d.polygon(sc([(12, 44), (23, 17), (51, 17), (51, 44)]), fill=DARK)
d.polygon(sc([(19, 39), (27, 22), (46, 22), (46, 39)]), fill=YELLOW)
d.line(sc([(36, 17), (31, 27), (39, 32), (33, 44)]), fill=DARK, width=4 * S)
d.line(sc([(39, 32), (48, 27)]), fill=DARK, width=3 * S)
d.line(sc([(31, 27), (22, 34)]), fill=DARK, width=3 * S)
save(im, "broken")

im, d = badge(YELLOW, True)  # 窗框裡一個往下的箭頭
d.line(sc([(12, 44), (23, 17), (51, 17), (51, 44)]), fill=DARK, width=5 * S)
d.line(sc([(12, 44), (51, 44)]), fill=DARK, width=6 * S)
d.rectangle([33 * S, 20 * S, 39 * S, 32 * S], fill=DARK)
d.polygon(sc([(27, 30), (45, 30), (36, 41)]), fill=DARK)
save(im, "down")

# 車輛環狀選單的幾格：紅牌縮到和原版圖示差不多大，隱藏的多一條斜線，設定的換成齒輪
cog, d = badge(RED)
gear(d, WHITE, RED)
for name, face in (("show", red), ("hide", red), ("settings", cog)):
    im = Image.new("RGBA", face.size, (0, 0, 0, 0))
    im.alpha_composite(face.resize((48 * S, 48 * S), Image.LANCZOS), (8 * S, 8 * S))
    if name == "hide":
        d = ImageDraw.Draw(im)
        for width, color in ((13, DARK), (6, WHITE)):
            r = width / 2
            d.line(sc([(9, 55), (55, 9)]), fill=color, width=width * S)
            for x, y in ((9, 55), (55, 9)):
                d.ellipse([(x - r) * S, (y - r) * S, (x + r) * S, (y + r) * S], fill=color)
    save(im, name)
print("已寫入", OUT)
