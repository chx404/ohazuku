"""
OHAZUKU app icon generator.

MIUI X language: deep near-black disc, a blue->purple gradient ring, and a
crisp shell-prompt glyph ( >_ ) in white. Rendered at 1024 px and downsampled
with Lanczos for clean edges on the watch's small round display.
"""
from PIL import Image, ImageDraw
import math

S = 1024
SS = 4                      # supersample factor
W = S * SS

img = Image.new("RGBA", (W, W), (0, 0, 0, 0))
d = ImageDraw.Draw(img)

cx = cy = W / 2
R = W * 0.47

# ---- base disc: subtle vertical gradient, near black -----------------------
top = (18, 20, 26)
bot = (5, 6, 9)
for i in range(int(R * 2)):
    t = i / (R * 2)
    r = int(top[0] + (bot[0] - top[0]) * t)
    g = int(top[1] + (bot[1] - top[1]) * t)
    b = int(top[2] + (bot[2] - top[2]) * t)
    y0 = cy - R + i
    # horizontal chord at this y
    dy = (y0 - cy)
    if abs(dy) <= R:
        half = math.sqrt(max(R * R - dy * dy, 0))
        d.line([(cx - half, y0), (cx + half, y0)], fill=(r, g, b, 255))

# ---- gradient ring: blue -> purple ----------------------------------------
ring_r = R * 0.86
ring_w = W * 0.036
steps = 720
a0 = (59, 130, 246)         # #3B82F6
a1 = (139, 92, 246)         # #8B5CF6
for i in range(steps):
    t = i / steps
    ang = -90 + t * 360
    col = (
        int(a0[0] + (a1[0] - a0[0]) * t),
        int(a0[1] + (a1[1] - a0[1]) * t),
        int(a0[2] + (a1[2] - a0[2]) * t),
        255,
    )
    rad = math.radians(ang)
    x = cx + math.cos(rad) * ring_r
    y = cy + math.sin(rad) * ring_r
    d.ellipse([x - ring_w / 2, y - ring_w / 2, x + ring_w / 2, y + ring_w / 2], fill=col)

# soften the ring ends into a fade (arc highlight)
# ---- glyph: >_ -------------------------------------------------------------
stroke = int(W * 0.042)
white = (255, 255, 255, 255)
dim = (255, 255, 255, 205)

# chevron: apex slightly right of centre so the pair reads as balanced
arm = W * 0.095
apex_x = cx + W * 0.010
apex_y = cy - W * 0.010
left_x = apex_x - arm
d.line([(left_x, apex_y - arm), (apex_x, apex_y), (left_x, apex_y + arm)],
       fill=white, width=stroke, joint="curve")

# underscore: sits on the chevron's baseline, clear of the lower arm
ux0 = apex_x + arm * 0.42
ux1 = ux0 + arm * 0.86
uy = apex_y + arm * 0.86
d.line([(ux0, uy), (ux1, uy)], fill=dim, width=stroke)

# ---- downsample ------------------------------------------------------------
img = img.resize((S, S), Image.LANCZOS)
out = r"C:\Users\10720\Documents\Codex\2026-11-29\k\outputs\work\ohazuku-probe\AppScope\resources\base\media\oz_icon.png"
img.save(out, "PNG")

# a preview on a mid-grey backdrop so the shape is visible in chat
prev = Image.new("RGBA", (S, S), (28, 28, 32, 255))
prev.alpha_composite(img)
prev.convert("RGB").save(
    r"C:\Users\10720\Documents\Codex\2026-11-29\k\outputs\ohazuku-icon-preview.png", "PNG")

print("icon written", out)
