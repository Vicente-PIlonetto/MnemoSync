from __future__ import annotations

import subprocess
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont


ROOT = Path(__file__).resolve().parent.parent
ASSETS = ROOT / "assets"


def serif_font() -> str:
    return subprocess.check_output(
        ["fc-match", "Noto Serif Display:style=Black Italic", "-f", "%{file}"],
        text=True,
    ).strip()


def main() -> None:
    size = 1024
    canvas = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    draw = ImageDraw.Draw(canvas)
    draw.rounded_rectangle((24, 24, 1000, 1000), radius=215, fill="#183654")
    draw.rounded_rectangle((62, 62, 962, 962), radius=178, outline="#74B9C1", width=18)

    font = ImageFont.truetype(serif_font(), 735)
    bounds = draw.textbbox((0, 0), "M", font=font)
    width = bounds[2] - bounds[0]
    height = bounds[3] - bounds[1]
    x = (size - width) / 2 - bounds[0] - 14
    y = (size - height) / 2 - bounds[1] - 12
    draw.text((x, y), "M", font=font, fill="#F8F4E9", stroke_width=2)

    ASSETS.mkdir(exist_ok=True)
    canvas.save(ASSETS / "MnemoSync.png")
    canvas.save(ASSETS / "MnemoSync.ico", sizes=[(n, n) for n in (16, 24, 32, 48, 64, 128, 256)])


if __name__ == "__main__":
    main()
