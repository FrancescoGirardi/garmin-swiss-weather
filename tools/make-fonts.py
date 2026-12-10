#!/usr/bin/env python3
"""Build the Inter bitmap fonts used by the watch app.

Connect IQ reads AngelCode BMFont text files (.fnt) with one PNG page.
Run from the project root:

    python3 tools/make-fonts.py /path/to/inter/otf/folder

Inter is released under the SIL Open Font License 1.1 (rsms.me/inter).
"""
import sys
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont

LATIN = [chr(c) for c in range(0x20, 0x7F)] + [chr(c) for c in range(0xA0, 0x100)]
EXTRA = ["−", "–", "’", "…", "‹"]  # minus, en dash, ’, …, ‹
TEXT = LATIN + EXTRA
DIGITS = list("0123456789-−° ")
# The glance runs with little memory, so its fonts hold only what it draws.
GLANCE_DIGITS = list("0123456789-−°% ")
GLANCE_TEXT = sorted(set(
    "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789 .:-/%°·−"))

# id, Inter file, pixel size, characters, tight (cap-height line box)
FONTS = [
    ("inter_hero", "Inter-Light.otf", 92, DIGITS, True),
    ("inter_row", "Inter-Regular.otf", 28, TEXT, False),
    ("inter_row_strong", "Inter-Medium.otf", 28, TEXT, False),
    ("inter_small", "Inter-Regular.otf", 22, TEXT, False),
    ("glance_big", "Inter-Light.otf", 46, GLANCE_DIGITS, True),
    ("glance_small", "Inter-Regular.otf", 19, GLANCE_TEXT, False),
]
ATLAS_WIDTH = 512
PAD = 2


def build(src, out, name, file, size, chars, tight):
    font = ImageFont.truetype(str(src / file), size)
    ascent, descent = font.getmetrics()
    cap_top = font.getbbox("H", anchor="ls")[1]  # negative: above baseline
    if tight:
        # The line box starts at the cap height, so drawing at y puts the
        # top of the digits at y. These glyphs have no descenders.
        base = -cap_top + 1
        line_height = base + 2
    else:
        base = ascent
        line_height = ascent + descent

    glyphs = []
    for ch in chars:
        box = font.getbbox(ch, anchor="ls")
        w, h = max(0, box[2] - box[0]), max(0, box[3] - box[1])
        img = None
        if w > 0 and h > 0:
            img = Image.new("L", (w, h), 0)
            ImageDraw.Draw(img).text((-box[0], -box[1]), ch, font=font, fill=255, anchor="ls")
        glyphs.append((ch, box, w, h, img, round(font.getlength(ch))))

    # Shelf packing, tallest glyphs first.
    order = sorted(range(len(glyphs)), key=lambda i: -glyphs[i][3])
    x = y = shelf = 0
    pos = {}
    for i in order:
        w, h = glyphs[i][2], glyphs[i][3]
        if x + w + PAD > ATLAS_WIDTH:
            x, y, shelf = 0, y + shelf + PAD, 0
        pos[i] = (x, y)
        x += w + PAD
        shelf = max(shelf, h)
    height = 1
    while height < y + shelf + PAD:
        height *= 2
    if name.startswith("glance"):
        height = y + shelf + PAD  # no spare rows: memory is tight in the glance

    # White glyphs with matching alpha, so any channel holds the coverage.
    atlas = Image.new("RGBA", (ATLAS_WIDTH, height), (0, 0, 0, 0))
    lines = []
    for i, (ch, box, w, h, img, advance) in enumerate(glyphs):
        px, py = pos[i]
        if img is not None:
            atlas.paste(Image.merge("RGBA", (img, img, img, img)), (px, py))
        lines.append(
            f"char id={ord(ch)} x={px} y={py} width={w} height={h} "
            f"xoffset={box[0]} yoffset={base + box[1]} xadvance={advance} page=0 chnl=15"
        )
    atlas.save(out / f"{name}.png")
    header = [
        f'info face="Inter" size={size} bold=0 italic=0 charset="" unicode=1 '
        f"stretchH=100 smooth=1 aa=1 padding=0,0,0,0 spacing={PAD},{PAD}",
        f"common lineHeight={line_height} base={base} scaleW={ATLAS_WIDTH} "
        f"scaleH={height} pages=1 packed=0",
        f'page id=0 file="{name}.png"',
        f"chars count={len(lines)}",
    ]
    (out / f"{name}.fnt").write_text("\n".join(header + lines) + "\n")
    print(f"{name}: {len(lines)} glyphs, {ATLAS_WIDTH}x{height}, line {line_height}, base {base}")


def main():
    src = Path(sys.argv[1] if len(sys.argv) > 1 else "/usr/share/fonts/opentype/inter")
    out = Path("resources/fonts")
    out.mkdir(parents=True, exist_ok=True)
    for spec in FONTS:
        build(src, out, *spec)


if __name__ == "__main__":
    main()
