# Wallpaper ASCII

Renders the current wallpaper as monospace ASCII characters on the desktop: every
character cell of the art is one averaged patch of the wallpaper, tinted with that
patch's own colour (or with one colour of your choice), so the desktop ends up
looking like a terminal printout of the picture behind it.

![The wallpaper as ASCII art](screenshot.jpg)

The art follows the wallpaper: dark clouds become dense characters, the bright
nebula core becomes the light end of the ramp, and individual stars survive as
sparse bright cells. It re-samples automatically whenever the wallpaper changes.

## How it works

1. `ascii_helper.py` opens the wallpaper image, downsamples it to a character grid
   (area average — the colour of a character is the colour of everything inside
   its cell) and prints one JSON object of RGB values on stdout. The process then
   exits; nothing is written to disk and nothing is fetched from the network.
   On JPEGs the decoder is asked for a reduced-resolution draft *before* any
   pixels are loaded, so even a 12 000-pixel wallpaper never exists at full size
   in memory.
2. The plugin's service keeps the grids in a store shared with the desktop widget.
   One grid per (wallpaper, screen geometry); samples nothing asks for any more
   are pruned, so switching wallpapers or the resolution does not pile memory up.
3. The widget maps each cell's luminance onto your character ramp and paints the
   whole screen as **a single `Text` item** — never one item per character. In
   original-colour mode the characters are grouped into colour runs (quantised to
   five bits per channel and merged across neighbouring cells), which keeps the
   rich-text document small. The font's glyph cache only ever holds the ramp's
   characters, and no image of the wallpaper is loaded into the scene at all.

Steady-state cost is a few hundred kilobytes per screen for the grids and one text
layout each; the sampling itself runs once per wallpaper change and exits.

## Requirements

- Caelestia shell 2.6.3 or newer, with desktop widgets enabled.
- `python3` and [Pillow](https://pypi.org/project/Pillow/) (`python3 -m pip install pillow`).
  Without Pillow the art stays off and the desktop shows a short note saying why.

## Settings

| Setting | Default | What it does |
| --- | --- | --- |
| Columns | 160 | Character columns; rows follow the screen height, so this is the resolution knob (40–400). |
| Font | *(system monospace)* | Monospace font for the art. |
| Characters | `@%#*+=-:. ` | The ramp from darkest to lightest. More characters, finer detail. |
| Invert ramp | off | Bright areas get the dense characters instead of the dark ones. |
| Hide wallpaper | on | Paints an opaque background behind the characters. Turn off to let the real wallpaper show through the gaps between characters. |
| Color mode | Original | **Original** tints each character with the wallpaper's colour; **Mono** paints the whole ramp with one colour; **1-bit** keeps two characters and a brightness cut. |
| Mono color | *(theme text colour)* | Hex colour for Mono and 1-bit, e.g. `#ff8800`. |
| 1-bit cut | 50 | Brightness (0–100) at which 1-bit mode switches to the light character. |

Settings changes take effect immediately (the plugin reloads itself); the art is
re-sampled only when the wallpaper or the resolution actually changes.

## Install

Copy this folder to `~/.config/caelestia/plugins/wallpaper-ascii/`, enable it in
Nexus → Plugins and grant its capabilities (`background`, `files:read`,
`process`). Or contribute it to the community store: copy the folder into
`plugins/` of [caelestia-kde-plugins](https://github.com/caelestia-kde-plugins)
and open a pull request; it passes `scripts/validate.py` and
`scripts/check_safety.py` as-is.

## Limits

- Videos, animated wallpapers and GIFs have no stable frame to sample, so they
  are left alone (the desktop shows its normal wallpaper instead). SVG wallpapers
  are skipped as well — the helper cannot decode them.
- The art samples the whole image per screen. With a wallpaper that spans several
  monitors, each screen shows the complete picture rather than its slice.
- The ramp's characters should exist in the chosen font; ASCII and the common
  block characters (`█▓▒░`) are safe, anything exotic will show as tofu.