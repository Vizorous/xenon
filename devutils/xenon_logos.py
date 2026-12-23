#!/usr/bin/env python3
"""
Draws Xenon's in-browser logos into resources/branding (run by hand, only when
the icon changes; the results are committed).

    "/Applications/Xcode.app/Contents/Applications/Icon Composer.app/Contents/Executables/ictool" \\
        $PWD/resources/assets/AppIcon.icon --export-image --output-file icon.png \\
        --platform macOS --rendition Default --width 1024 --height 1024 --scale 1
    python3 devutils/xenon_logos.py icon.png

`he resources` copies them over Helium's, as listed in resources/xenon_resources.txt.
"""

from pathlib import Path
import sys

from PIL import Image, ImageDraw, ImageFont

OUT = Path(__file__).resolve().parent.parent / 'resources' / 'branding'
FONT = '/System/Library/Fonts/SFNS.ttf'
SS = 8  # supersampling

# The X on a 256 grid: end points of the two bars, and their width.
LO, HI, WIDTH = 60, 196, 36
TOP, BOTTOM = '#8B52D4', '#3E275D'


def app_icon(source):
    """The app icon without its transparent margin and shadow, square."""
    img = Image.open(source).convert('RGBA')
    box = img.getchannel('A').point(lambda a: 255 if a > 200 else 0).getbbox()
    side = max(box[2] - box[0], box[3] - box[1])
    cx, cy = (box[0] + box[2]) / 2, (box[1] + box[3]) / 2
    left, top = round(cx - side / 2), round(cy - side / 2)
    return img.crop((left, top, left + side, top + side))


def draw_x(draw, x, y, size, color):
    """The plain X in a size x size square at x, y."""
    k = size / 256
    r = WIDTH * k / 2
    for a, b in (((LO, LO), (HI, HI)), ((HI, LO), (LO, HI))):
        (ax, ay), (bx, by) = [(x + px * k, y + py * k) for px, py in (a, b)]
        draw.line((ax, ay, bx, by), fill=color, width=round(2 * r))
        for px, py in ((ax, ay), (bx, by)):
            draw.ellipse((px - r, py - r, px + r, py + r), fill=color)


def mono(size, color):
    img = Image.new('RGBA', (size * SS, size * SS), color[:3] + (0,))
    # The mark fills the square: scale the 256 grid so the X reaches the edges.
    full = size * SS * 256 / (HI - LO + WIDTH)
    off = -(LO - WIDTH / 2) * full / 256
    draw_x(ImageDraw.Draw(img), off, off, full, color)
    return img.resize((size, size), Image.LANCZOS)


def wordmark(scale, color):
    """140 x 32 (times scale): the X and the name."""
    width, height = 140 * scale, 32 * scale
    img = Image.new('RGBA', (width * SS, height * SS), color[:3] + (0,))
    font = ImageFont.truetype(FONT, 27 * scale * SS)
    font.set_variation_by_axes([100, 28, 400, 500])
    ImageDraw.Draw(img).text((38 * scale * SS, height * SS / 2), 'Xenon',
                             font=font, fill=color, anchor='lm')
    img = img.resize((width, height), Image.LANCZOS)
    mark = mono(24 * scale, color)
    img.alpha_composite(mark, (2 * scale, 4 * scale))
    return img


def main():
    icon = app_icon(sys.argv[1])
    for size in (16, 24, 32, 48, 64, 128, 256):
        icon.resize((size, size), Image.LANCZOS).save(OUT / f'product_logo_{size}.png', optimize=True)
    black, white = (0, 0, 0, 255), (255, 255, 255, 255)
    mono(22, black).save(OUT / 'product_logo_22_mono.png', optimize=True)
    for suffix, scale in (('', 1), ('_200', 2)):
        wordmark(scale, black).save(OUT / f'product_logo{suffix}.png', optimize=True)
        wordmark(scale, white).save(OUT / f'product_logo_white{suffix}.png', optimize=True)
    (OUT / 'product_logo.svg').write_text(
        '<svg width="256" height="256" viewBox="0 0 256 256" fill="none" '
        'xmlns="http://www.w3.org/2000/svg"><defs><linearGradient id="g" x1="0" y1="0" '
        f'x2="0" y2="1"><stop stop-color="{TOP}"/><stop offset="1" stop-color="{BOTTOM}"/>'
        '</linearGradient></defs><rect width="256" height="256" rx="58" fill="url(#g)"/>'
        f'<path d="M{LO} {LO}L{HI} {HI}M{HI} {LO}L{LO} {HI}" stroke="#fff" '
        f'stroke-opacity=".8" stroke-width="{WIDTH}" stroke-linecap="round"/></svg>\n',
        encoding='utf-8')


if __name__ == '__main__':
    main()
