"""Generate the 1024px app icon (spruce gradient, granite peaks with snow, orange sun)."""
import sys
from PIL import Image, ImageDraw, ImageFilter

S = 1024
out = sys.argv[1]
img = Image.new("RGB", (S, S))
top, bot = (34, 112, 88), (12, 44, 35)
px = img.load()
for y in range(S):
    t = y / (S - 1)
    c = tuple(int(top[i] * (1 - t) + bot[i] * t) for i in range(3))
    for x in range(S):
        px[x, y] = c
d = ImageDraw.Draw(img, "RGBA")
# sun
sun = Image.new("RGBA", (S, S), (0, 0, 0, 0))
ImageDraw.Draw(sun).ellipse([600, 180, 800, 380], fill=(255, 122, 26, 255))
img.paste(sun.filter(ImageFilter.GaussianBlur(2)), (0, 0), sun)
# back range
d.polygon([(0, 700), (180, 470), (300, 560), (470, 330), (620, 520), (760, 410), (1024, 690), (1024, 1024), (0, 1024)], fill=(20, 70, 56, 255))
# main peak
d.polygon([(90, 1024), (470, 300), (560, 420), (640, 360), (980, 1024)], fill=(236, 240, 238, 255))
d.polygon([(470, 300), (560, 420), (640, 360), (700, 470), (610, 450), (540, 520), (470, 430), (390, 520), (330, 470)], fill=(255, 255, 255, 255))
# shaded face
d.polygon([(470, 300), (520, 1024), (90, 1024)], fill=(200, 210, 207, 120))
# trail
d.line([(300, 1024), (360, 900), (330, 820), (420, 720), (400, 640), (470, 560)], fill=(255, 122, 26, 255), width=22, joint="curve")
img.save(out)
print(out)
