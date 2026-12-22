"""Generate RoutePilot's original raster app mark using Pillow."""
from pathlib import Path
from PIL import Image, ImageDraw

root = Path(__file__).resolve().parents[1]
icon_path = root / "ios/RoutePilot/Assets.xcassets/AppIcon.appiconset"
icon_path.mkdir(parents=True, exist_ok=True)
size = 1024
canvas = Image.new("RGB", (size, size))
draw = ImageDraw.Draw(canvas)
for row in range(size):
    f = row / (size - 1)
    color = tuple(round(a + (b - a) * f) for a, b in zip((10, 46, 90), (7, 20, 46)))
    draw.line((0, row, size, row), fill=color)
for x in range(128, size, 128):
    draw.line((x, 0, x - 280, size), fill="#1b3962", width=4)
for y in range(128, size, 128):
    draw.line((0, y, size, y + 144), fill="#1b3962", width=4)
path = [(270, 738), (393, 599), (358, 485), (489, 359), (617, 468), (756, 309)]
draw.line(path, fill="#112949", width=64, joint="curve")
draw.line(path, fill="#82e7df", width=39, joint="curve")
for x, y in (path[0], path[-1]):
    draw.ellipse((x - 62, y - 62, x + 62, y + 62), fill="#f1fffe")
    draw.ellipse((x - 29, y - 29, x + 29, y + 29), fill="#125779")
canvas.save(icon_path / "RoutePilot.png")
canvas.save(root / "assets/RoutePilot.ico", sizes=[(16, 16), (24, 24), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)])
(root / "ios/RoutePilot/Assets.xcassets/Contents.json").write_text('{"info":{"version":1,"author":"xcode"}}\n')
(icon_path / "Contents.json").write_text('{"images":[{"filename":"RoutePilot.png","idiom":"universal","platform":"ios","size":"1024x1024"}],"info":{"version":1,"author":"xcode"}}\n')
