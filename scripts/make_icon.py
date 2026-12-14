"""Draws Mirage's app icon (a sunset with heat-shimmer bands) and writes AppIcon.icns."""
import math, sys
import cairocffi as cairo
from PIL import Image, ImageFilter

S = 1024
BODY = 824          # macOS icon grid: 824pt body inside a 1024 canvas
OFF = (S - BODY) / 2

def squircle(ctx, x, y, size, n=5.0, steps=720):
    r = size / 2
    cx, cy = x + r, y + r
    for i in range(steps + 1):
        t = 2 * math.pi * i / steps
        c, s = math.cos(t), math.sin(t)
        px = cx + r * math.copysign(abs(c) ** (2 / n), c)
        py = cy + r * math.copysign(abs(s) ** (2 / n), s)
        if i == 0:
            ctx.move_to(px, py)
        else:
            ctx.line_to(px, py)
    ctx.close_path()

def hexc(h, a=1.0):
    h = h.lstrip('#')
    return tuple(int(h[i:i + 2], 16) / 255 for i in (0, 2, 4)) + (a,)

def draw_body(path):
    surf = cairo.ImageSurface(cairo.FORMAT_ARGB32, S, S)
    ctx = cairo.Context(surf)
    squircle(ctx, OFF, OFF, BODY)
    ctx.clip()

    # Sky
    sky = cairo.LinearGradient(0, OFF, 0, OFF + BODY)
    for stop, color in [(0.00, '#120E38'), (0.30, '#2E1C6E'), (0.50, '#6A2C8E'),
                        (0.64, '#C2417A'), (0.74, '#FF7A5C'), (0.80, '#FFB067')]:
        sky.add_color_stop_rgba(stop, *hexc(color))
    ctx.set_source(sky)
    ctx.paint()

    # A few stars
    import random
    random.seed(7)
    for _ in range(26):
        x = random.uniform(OFF + 60, OFF + BODY - 60)
        y = random.uniform(OFF + 50, OFF + BODY * 0.38)
        r = random.uniform(1.6, 3.6)
        ctx.arc(x, y, r, 0, 2 * math.pi)
        ctx.set_source_rgba(1, 1, 1, random.uniform(0.35, 0.8))
        ctx.fill()

    horizon = OFF + BODY * 0.69
    cx, sun_r = S / 2, 200
    sun_cy = horizon - 40

    # Sun glow
    glow = cairo.RadialGradient(cx, sun_cy, sun_r * 0.6, cx, sun_cy, sun_r * 2.3)
    glow.add_color_stop_rgba(0, *hexc('#FFB36B', 0.55))
    glow.add_color_stop_rgba(1, *hexc('#FF6F7A', 0.0))
    ctx.set_source(glow)
    ctx.paint()

    # Sun disc, cut by shimmer bands that thicken toward the horizon
    ctx.save()
    ctx.rectangle(0, 0, S, horizon)
    ctx.clip()
    sun = cairo.LinearGradient(0, sun_cy - sun_r, 0, sun_cy + sun_r)
    sun.add_color_stop_rgba(0.0, *hexc('#FFF1B8'))
    sun.add_color_stop_rgba(0.55, *hexc('#FFC06E'))
    sun.add_color_stop_rgba(1.0, *hexc('#FF7B6B'))
    ctx.arc(cx, sun_cy, sun_r, 0, 2 * math.pi)
    ctx.set_source(sun)
    ctx.fill()
    ctx.restore()

    # Wavy shimmer bands cut through the sun (the "mirage")
    ctx.save()
    ctx.arc(cx, sun_cy, sun_r + 1, 0, 2 * math.pi)
    ctx.clip()
    ctx.rectangle(0, 0, S, horizon)
    ctx.clip()
    y = sun_cy - 58
    thickness = 6
    while y < horizon + 10:
        ctx.new_path()
        amp, wave = 4.5, 130
        x0 = cx - sun_r - 10
        ctx.move_to(x0, y)
        for i in range(0, int(2 * sun_r + 20) + 1, 4):
            xx = x0 + i
            ctx.line_to(xx, y + amp * math.sin(xx / wave * 2 * math.pi))
        ctx.set_line_width(thickness)
        band = cairo.LinearGradient(0, sun_cy - sun_r, 0, horizon)
        band.add_color_stop_rgba(0, *hexc('#C2417A'))
        band.add_color_stop_rgba(1, *hexc('#EE5E78'))
        ctx.set_source(band)
        ctx.stroke()
        y += thickness + 14
        thickness += 4
    ctx.restore()

    # Water / sand below the horizon
    ground = cairo.LinearGradient(0, horizon, 0, OFF + BODY)
    ground.add_color_stop_rgba(0, *hexc('#3B1E63'))
    ground.add_color_stop_rgba(1, *hexc('#120A2C'))
    ctx.rectangle(0, horizon, S, OFF + BODY - horizon)
    ctx.set_source(ground)
    ctx.fill()

    # Reflection streaks
    ctx.set_line_cap(cairo.LINE_CAP_ROUND)
    rows = [(horizon + 26, 300, 11, 0.85), (horizon + 64, 230, 10, 0.7), (horizon + 100, 170, 9, 0.55),
            (horizon + 134, 118, 8, 0.42), (horizon + 164, 74, 7, 0.32), (horizon + 190, 40, 6, 0.25)]
    for yy, width, lw, alpha in rows:
        grad = cairo.LinearGradient(cx - width, 0, cx + width, 0)
        grad.add_color_stop_rgba(0, *hexc('#FF8F6B', 0))
        grad.add_color_stop_rgba(0.5, *hexc('#FFC47A', alpha))
        grad.add_color_stop_rgba(1, *hexc('#FF8F6B', 0))
        ctx.move_to(cx - width, yy)
        ctx.line_to(cx + width, yy)
        ctx.set_line_width(lw)
        ctx.set_source(grad)
        ctx.stroke()

    # Glassy top sheen
    sheen = cairo.LinearGradient(0, OFF, 0, OFF + BODY * 0.45)
    sheen.add_color_stop_rgba(0, 1, 1, 1, 0.16)
    sheen.add_color_stop_rgba(1, 1, 1, 1, 0.0)
    ctx.set_source(sheen)
    ctx.paint()

    # Hairline edge
    ctx.reset_clip()
    squircle(ctx, OFF + 1.5, OFF + 1.5, BODY - 3)
    ctx.set_line_width(3)
    ctx.set_source_rgba(1, 1, 1, 0.14)
    ctx.stroke()

    surf.write_to_png(path)

def compose(body_png, out_png):
    body = Image.open(body_png).convert("RGBA")
    # Soft drop shadow like Apple's template
    alpha = body.split()[-1]
    shadow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    shadow_layer = Image.new("RGBA", (S, S), (0, 0, 0, 110))
    shadow.paste(shadow_layer, (0, 12), alpha)
    shadow = shadow.filter(ImageFilter.GaussianBlur(18))
    canvas = Image.alpha_composite(shadow, body)
    canvas.save(out_png)
    return canvas

if __name__ == "__main__":
    out_dir = sys.argv[1]
    draw_body("/tmp/mirage_body.png")
    icon = compose("/tmp/mirage_body.png", f"{out_dir}/AppIcon-1024.png")
    sizes = [(16, 16), (32, 32), (64, 64), (128, 128), (256, 256), (512, 512), (1024, 1024)]
    icon.save(f"{out_dir}/AppIcon.icns", sizes=sizes)
    print("wrote", out_dir)
