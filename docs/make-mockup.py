"""Builds docs/screenshots/macbook.png: the real panel screenshot open under the
menu bar of a drawn MacBook Pro-style laptop.

Run after `MiniBionic --screenshots docs/screenshots`:
    python3 docs/make-mockup.py
    python3 docs/make-mockup.py --transparent   # for dark web pages
"""
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont

SHOTS = Path(__file__).parent / "screenshots"
OUT = SHOTS / "macbook.png"

CANVAS = (2400, 1580)
LID = (200, 60, 2200, 1350)           # outer lid, includes bezel
SCREEN_INSET = 34
PT = 1.27                             # screen pixels per macOS point at this size
MENU_H = round(37 * PT)
FONT = "/System/Library/Fonts/SFNS.ttf"


def font(size, weight=None):
    f = ImageFont.truetype(FONT, size)
    if weight:
        try:
            f.set_variation_by_name(weight)
        except (OSError, ValueError):
            pass
    return f


def gradient(size, corners):
    """Smooth four-corner gradient: (top-left, top-right, bottom-left, bottom-right)."""
    tl, tr, bl, br = corners
    small = Image.new("RGB", (2, 2))
    small.putdata([tl, tr, bl, br])
    return small.resize(size, Image.BICUBIC)


def shadow(base, box, radius, blur, opacity, offset=(0, 0)):
    layer = Image.new("RGBA", base.size, (0, 0, 0, 0))
    x0, y0, x1, y1 = box
    ImageDraw.Draw(layer).rounded_rectangle(
        (x0 + offset[0], y0 + offset[1], x1 + offset[0], y1 + offset[1]), radius, fill=(0, 0, 0, opacity))
    base.alpha_composite(layer.filter(ImageFilter.GaussianBlur(blur)))


def running_icon():
    """The Mini Bionic 'running' icon, cut from the menu bar strip (light row, first cell)."""
    strip = Image.open(SHOTS / "menubar-icons.png").convert("RGBA")
    cell_w, row_h = strip.width // 3, round(strip.height * 34 / 94)
    cx, cy, half = cell_w // 2, row_h // 2, 18
    return strip.crop((cx - half, cy - half, cx + half, cy + half))


def draw_screen(screen):
    w, h = screen.size
    d = ImageDraw.Draw(screen)

    # A chat app on the desktop, using a local model, to show the point of the app.
    win = (150, 190, 1150, 1000)
    shadow(screen, win, 22, 30, 90, (0, 14))
    d.rounded_rectangle(win, 22, fill=(250, 250, 252, 255))
    d.rounded_rectangle((win[0], win[1], win[2], win[1] + 70), 22, fill=(238, 239, 243, 255))
    d.rectangle((win[0], win[1] + 48, win[2], win[1] + 70), fill=(238, 239, 243, 255))
    for i, color in enumerate([(255, 95, 87), (254, 188, 46), (40, 200, 64)]):
        d.ellipse((win[0] + 28 + i * 34, win[1] + 25, win[0] + 48 + i * 34, win[1] + 45), fill=color)
    d.text((win[0] + 400, win[1] + 22), "Chat · local model", fill=(90, 90, 96), font=font(24, "Semibold"))
    bubbles = [(False, 520, 2), (True, 600, 3), (False, 380, 1), (True, 660, 4)]
    y = win[1] + 110
    for mine, bw, lines in bubbles:
        bh = 36 + lines * 30
        x0 = win[2] - 50 - bw if mine else win[0] + 50
        d.rounded_rectangle((x0, y, x0 + bw, y + bh), 20,
                            fill=(214, 232, 255, 255) if mine else (236, 237, 241, 255))
        for line in range(lines):
            lw = bw - 60 - (80 if line == lines - 1 else 0)
            d.rounded_rectangle((x0 + 26, y + 26 + line * 30, x0 + 26 + lw, y + 38 + line * 30), 6,
                                fill=(150, 170, 200, 255) if mine else (190, 192, 200, 255))
        y += bh + 34

    # Menu bar.
    bar = Image.new("RGBA", (w, MENU_H), (255, 255, 255, 150))
    screen.alpha_composite(bar, (0, 0))
    menu_font, bold = font(round(13 * PT)), font(round(13 * PT), "Bold")
    x = 40
    for i, word in enumerate(["Chat", "File", "Edit", "View", "Window", "Help"]):
        f = bold if i == 0 else menu_font
        d.text((x, MENU_H // 2), word, fill=(20, 20, 22), font=f, anchor="lm")
        x += d.textlength(word, font=f) + 34
    notch_w = round(190 * PT)
    d.rounded_rectangle(((w - notch_w) // 2, -30, (w + notch_w) // 2, MENU_H), 18, fill=(8, 8, 9, 255))

    right = w - 36.0
    clock = "Sun Dec 13  1:42 PM"
    d.text((right, MENU_H // 2), clock, fill=(20, 20, 22), font=menu_font, anchor="rm")
    right -= d.textlength(clock, font=menu_font) + 40
    # Battery.
    d.rounded_rectangle((right - 44, MENU_H // 2 - 11, right - 6, MENU_H // 2 + 11), 6,
                        outline=(30, 30, 32), width=3)
    d.rectangle((right - 39, MENU_H // 2 - 6, right - 16, MENU_H // 2 + 6), fill=(30, 30, 32))
    d.rounded_rectangle((right - 4, MENU_H // 2 - 5, right, MENU_H // 2 + 5), 2, fill=(30, 30, 32))
    right -= 90

    # Mini Bionic icon, highlighted because its panel is open.
    icon = running_icon().resize((round(18 * PT * 1.15),) * 2, Image.LANCZOS)
    ix = int(right - icon.width)
    iy = (MENU_H - icon.height) // 2
    d.rounded_rectangle((ix - 12, 5, ix + icon.width + 12, MENU_H - 5), 10, fill=(255, 255, 255, 150))
    screen.alpha_composite(icon, (ix, iy))
    icon_center = ix + icon.width // 2

    # The panel, as a popover under the icon.
    panel = Image.open(SHOTS / "panel.png").convert("RGBA")
    pw = round(360 * PT)
    panel = panel.resize((pw, round(panel.height * pw / panel.width)), Image.LANCZOS)
    px = min(icon_center - pw // 2, w - pw - 16)
    py = MENU_H + 22
    box = (px, py, px + pw, py + panel.height)
    shadow(screen, box, 26, 28, 120, (0, 12))
    mask = Image.new("L", panel.size, 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, pw - 1, panel.height - 1), 26, fill=255)
    screen.paste(panel, (px, py), mask)
    d.polygon([(icon_center - 18, py + 1), (icon_center + 18, py + 1), (icon_center, py - 16)], fill=(255, 255, 255))


def main(transparent=False):
    canvas = (Image.new("RGBA", CANVAS, (0, 0, 0, 0)) if transparent else
              gradient(CANVAS, [(246, 247, 250), (238, 241, 247), (235, 238, 244), (228, 232, 240)]).convert("RGBA"))
    x0, y0, x1, y1 = LID

    # Lid with a black bezel and an aluminum edge.
    shadow(canvas, (x0 + 40, y1 - 40, x1 - 40, y1 + 60), 40, 40, 110)
    d = ImageDraw.Draw(canvas)
    d.rounded_rectangle((x0 - 6, y0 - 6, x1 + 6, y1 + 6), 52, fill=(178, 182, 190))
    d.rounded_rectangle(LID, 48, fill=(12, 12, 13))

    sx0, sy0 = x0 + SCREEN_INSET, y0 + SCREEN_INSET
    size = (x1 - x0 - 2 * SCREEN_INSET, y1 - y0 - 2 * SCREEN_INSET - 20)
    screen = gradient(size, [(118, 152, 255), (196, 150, 255), (110, 200, 230), (255, 186, 150)]).convert("RGBA")
    draw_screen(screen)
    mask = Image.new("L", size, 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, size[0] - 1, size[1] - 1), 22, fill=255)
    canvas.paste(screen, (sx0, sy0), mask)

    # Base: a thin aluminum slab with a thumb cut-out.
    base = (x0 - 150, y1 + 4, x1 + 150, y1 + 52)
    d.rounded_rectangle(base, 26, fill=(196, 200, 207))
    d.rectangle((base[0] + 30, base[1], base[2] - 30, base[1] + 14), fill=(214, 217, 223))
    d.rounded_rectangle((CANVAS[0] // 2 - 170, base[1], CANVAS[0] // 2 + 170, base[1] + 16), 10, fill=(170, 174, 182))

    out = SHOTS / "macbook-transparent.png" if transparent else OUT
    (canvas if transparent else canvas.convert("RGB")).save(out, optimize=True)
    print(f"wrote {out}")


if __name__ == "__main__":
    import sys
    main(transparent="--transparent" in sys.argv)
