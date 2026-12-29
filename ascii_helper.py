#!/usr/bin/env python3
"""Downsample a wallpaper image into a compact RGB grid.

Wallpaper ASCII runs this helper once per wallpaper change: it averages the
image into a cols-by-rows grid of RGB cells and prints one JSON object on
stdout. The QML side of the plugin maps luminance to characters and renders
them itself, so nothing is written to disk and nothing is fetched from the
network. The process exits as soon as the grid is printed; the only thing it
holds in memory is the decoded image, and JPEG decoding can happen at a
fraction of the native resolution (draft mode) so a huge wallpaper never
exists at full size.

Requires: python3 and Pillow (``python3 -m pip install pillow``).
"""
from __future__ import annotations

import argparse
import json
import sys

EXIT_USAGE = 2
EXIT_MISSING_PILLOW = 3
EXIT_BAD_IMAGE = 4


def box_filter():
    """The area-average resampling filter, whichever name this Pillow uses.

    Pillow >= 9.4 moved the resampling enums under ``Image.Resampling`` and
    Pillow 10 dropped the old module-level constants, so try both.
    """
    from PIL import Image

    try:
        return Image.Resampling.BOX
    except AttributeError:
        return Image.BOX


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Downsample a wallpaper image into an RGB grid for Wallpaper ASCII."
    )
    parser.add_argument("--wallpaper", required=True, help="path of the image to sample")
    parser.add_argument("--cols", type=int, required=True, help="grid width in characters")
    parser.add_argument("--rows", type=int, required=True, help="grid height in characters")
    args = parser.parse_args(argv)

    if args.cols < 1 or args.rows < 1:
        print("cols and rows must be positive", file=sys.stderr)
        return EXIT_USAGE

    try:
        from PIL import Image, ImageOps
    except ImportError:
        print("Pillow is not installed (python3 -m pip install pillow)", file=sys.stderr)
        return EXIT_MISSING_PILLOW

    try:
        image = Image.open(args.wallpaper)
    except Exception as error:  # any decode failure is reported the same way
        print(f"cannot open {args.wallpaper}: {error}", file=sys.stderr)
        return EXIT_BAD_IMAGE

    # JPEG can decode at a fraction of its native resolution. Ask for roughly
    # four pixels per character before any pixels are loaded, so a
    # 12 000-pixel-wide wallpaper is never held at full size. Formats without
    # draft support simply ignore this.
    if hasattr(image, "draft"):
        try:
            image.draft("RGB", (args.cols * 4, args.rows * 4))
        except Exception:
            pass

    image = ImageOps.exif_transpose(image)
    image = image.convert("RGB")
    # BOX averages over each cell's footprint: the colour of a character is
    # the colour of everything inside it, which is what ASCII art wants.
    image = image.resize((args.cols, args.rows), box_filter())

    # One flat list of channel values, row by row. Pillow 13 renamed the
    # pixel accessor; older versions are still supported through getdata().
    try:
        pixels = image.get_flattened_data()
    except AttributeError:
        pixels = image.getdata()
    rgb = [value for pixel in pixels for value in pixel]
    print(json.dumps({"w": args.cols, "h": args.rows, "rgb": rgb}, separators=(",", ":")))
    return 0


if __name__ == "__main__":
    sys.exit(main())