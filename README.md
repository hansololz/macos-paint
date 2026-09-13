# Paint

A small macOS pixel editor in the spirit of Windows Paint. Every tool replaces
pixels outright: there is no anti-aliasing, smudging or blending anywhere.

## Build & run

Requires macOS 14+ and the Xcode Command Line Tools (Swift 5.9+).

```sh
./build.sh --run        # builds build/Paint.app and opens it
```

You can also open `Package.swift` in Xcode. To regenerate the app icon:
`swiftc -O -o /tmp/mkicon Resources/make-icon.swift && /tmp/mkicon /tmp/Paint.iconset && iconutil -c icns /tmp/Paint.iconset -o Resources/Paint.icns`.

## Tools

| Tool      | Key | Left button                      | Right button                                          |
|-----------|-----|----------------------------------|-------------------------------------------------------|
| Pencil    | P   | square stamp of primary color (1 px by default) | same with secondary color                  |
| Eraser    | X   | paints the secondary color       | replaces only the primary color with the secondary    |
| Fill      | G   | flood fill with primary          | flood fill with secondary                             |
| Picker    | I   | sets primary from pixel          | sets secondary from pixel                             |
| Double Fill | B | fills every color up to the boundary color, primary | same with secondary                    |
| Line      | L   | straight line, primary           | straight line, secondary                              |
| Double Eraser | Z | paints the primary color over every color except the boundary and background colors | same with secondary |
| Rect      | R   | rectangle outline, primary       | rectangle outline, secondary                          |
| Select    | M   | drag to select, drag inside to move (source is filled with the secondary color) |

* The cursor shows the active tool: a crosshair marks the exact pixel and the tool's icon sits above and to the right of it. With the Select tool the cursor becomes a hand over a selection, where dragging moves it instead of selecting.
* Tools can also be picked by number: `1` Pencil, `2` Double Fill, `3` Eraser, `4` Picker, `5` Fill, `6` Line, `7` Double Eraser, `8` Rect, `9` Select (sidebar order).
* Pencil has two toggles in the sidebar, "Don't draw over boundary color" and "Don't draw over background color". With a toggle on, pixels of that color are left untouched when the pencil passes over them. Both settings are remembered between launches.
* Fill only replaces the connected area of one color. Double Fill paints over every color it can reach and stops only at pixels of the boundary color (or the canvas edge); clicking a boundary pixel does nothing.
* `F` toggles full screen (press it again to leave).
* `W` / `A` / `S` / `D` scroll the canvas up / left / down / right; hold two keys to scroll diagonally, and hold Shift to scroll further per press.
* The primary, secondary, boundary and background colors are remembered between launches; the Reset button under the color wells puts them back to black/white.
* `Tab` swaps the primary and secondary colors. `Q` / `E`, `[` / `]` or `←` / `→` change the size of the current tool (pencil, line and rectangle 1–64 px, eraser and double eraser 1–500 px); hold Shift for steps of 10. Each tool keeps its own size, and the sizes are remembered between launches.
* Every sized tool has three size presets, each with its own slider in the sidebar. `` ` `` switches to the next preset (Shift-`` ` `` to the previous one), or click a preset's number; the size keys and Control + scroll wheel edit the active preset. Moving a slider also makes that preset the active one. Presets and the active choice are per tool and remembered between launches.
* Palette (48 colors: grays plus 11 hues, in dark, vivid, muted and soft shades): click a swatch for the primary color, right-click for the secondary, double-click for the boundary color (the primary is left as it was before the double-click), Option-click for the background color. "Color Picker…" or clicking a color well opens the system color panel.
* The boundary and background colors are shown in their own wells below the primary/secondary wells. In the palette the boundary color is marked by a small dot in the swatch's bottom-right corner and the background color by a small ring in the top-left corner.

## Selection & clipboard

`⌘A` select all, `⌘D` deselect, `⌘C` / `⌘X` / `⌘V` copy, cut, paste. Pasted pixels float
until you press Return, click outside them, or switch tools; arrow keys nudge them, two held arrows diagonally
(Shift = 10 px). Delete clears the selection to the secondary color. With no selection,
`⌘C` copies the whole image. Pasting an image larger than the canvas grows the canvas
(anchored top-left, new pixels in the secondary color) so the whole image fits.

## Zoom & rulers

`⌘=` / `⌘-` zoom in and out by 10% per step, `⌘0` actual size, `⌘9` zoom to fit, `⌘'` toggles
the pixel grid (on by default, shown at 4× and above). `⌘`+scroll wheel also steps by 10%, pinching zooms
continuously, and the status bar slider covers 10% to 6400%; all zoom around the cursor. Control + scroll wheel changes the size of the current tool (up grows, down shrinks). View ▸ "Zoom with Scroll Wheel" makes the plain scroll wheel zoom
instead of scrolling. The rulers on the left, right and bottom show pixel coordinates and
follow the cursor.

## Files

Opens and saves PNG and BMP (File ▸ Save As… offers the format). Drop a PNG or BMP onto the
window to open it in that window (you are asked to save first if the canvas has unsaved
drawing on it), or onto the Dock icon to open it in a new window. PNG keeps transparency;
BMP is written as 24-bit with transparent pixels laid over white. Image ▸ Resize Canvas…,
Flip, Rotate and Clear Canvas are pixel-exact. At launch, and whenever you click the Dock
icon with no window open, Paint reopens the image you last worked on; if that was a blank or
never-saved canvas (or the file is gone), it starts with a new document instead.

## Debug helpers

* `PAINT_SELFTEST=1 build/Paint.app/Contents/MacOS/Paint` drives every tool with synthetic
  events and checks pixel results, undo and the PNG/BMP round trip.
* `PAINT_SNAPSHOT=/path/out.png` renders the window to a PNG and quits (`PAINT_DEMO=1` adds
  sample content, `PAINT_DROP=/path/image.png` simulates dropping that file onto the window).
