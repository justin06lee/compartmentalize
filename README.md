<div align="center">

<img src="assets/compartmentalize.svg" alt="compartmentalize" width="340" />

# compartmentalize

**A Mac paint program where any box you draw can become a whole new canvas.**<br>
*Paintbrush, but infinite, with dreams inside dreams.*

</div>

---

Compartmentalize is a fork of [Paintbrush](https://sourceforge.net/projects/paintbrush/), the classic MS Paint-style bitmap editor for macOS. It keeps Paintbrush's tools and pixel-art feel, wraps them in a full-bleed window with a few quiet, minimal controls, and changes two things:

- **The canvas is infinite.** There is no image size: pan forever and draw anywhere, and the canvas grows wherever you draw.
- **Boxes are doors.** Draw a closed shape, give it "dream layering" with the Dream tool, and click it: the window dives into the box, and you're on a fresh infinite canvas that lives inside it. Boxes inside that canvas lead deeper still. From the outside, a box is just your drawing with a faint lavender tint: what's inside stays inside until you go in.

It needs macOS 13 or later.

## The window

There's no title bar or toolbar strip, only the canvas and a few controls on it:

- **The toolbox** is a small notch hanging from the middle of the window's top edge: black in light mode, white in dark mode. Click it and the notch grows down into the full toolbar: the tools as icons, the shape style (outline / filled / both, for shape tools), the stroke width (a menu of line weights), the ink and background colours (two overlapping dots; click one for swatches, Swap Colours and More Colours…), and a pin. It folds back into the notch when the pointer moves away. Pin it, or use View ▸ Keep Tools Visible (**⌥⌘T**), to keep it open. The notch also works like a title bar: drag it (or any empty part of the open toolbar) to move the window, and double-click it for whatever your Mac does on a title-bar double-click (zoom, fill or minimise).
- **The breadcrumbs** at the bottom left show which canvas you're on, as plain text. Click a level to climb back up to it.
- **The zoom** at the bottom right. Click it for 100%.
- Hints and messages appear in a small capsule at the bottom centre, in the same colours as the notch.

It's dark by default. View ▸ Appearance switches between Dark, Light and following the system. A new canvas takes the appearance's colours (pure black with white ink, or pure white with black ink).

## Using it

| To | Do |
|---|---|
| Pan | Hold **space** and drag, two-finger scroll, or drag with the middle mouse button |
| Zoom | Pinch, **⌘-scroll**, the Zoom tool, or **⌘=** / **⌘-**. Click the zoom % at the bottom right for 100% |
| Make a dream box | Draw a closed outline with any tool (brush, rectangle, ellipse…), pick the **Dream** tool (the moon, last in the toolbox, or **D**), and click inside the outline |
| Dive into a box | Click it with the Dream tool, or **⌘-click** it with any tool |
| Come back out | **⌘↑** (Canvas ▸ Go Up a Level), **⇧⌘↑** for the top, or click a level in the breadcrumbs at the bottom left |
| Turn a box back into a plain shape | **⌥-click** it with the Dream tool (undoable) |
| Resize an image or selection | Select it with the **Selection** tool (or paste an image), then drag one of its corner handles. Hold **Shift** to keep its proportions |
| Colour the whole canvas | Click open canvas with the **paint bucket**: the colour pours out forever, everywhere the canvas reaches. Inside a closed shape it fills just that shape, as usual |
| Export what you drew | File ▸ Export Canvas as PNG… (**⇧⌘E**) saves the current canvas, cropped to what's drawn on it |

A dream box is whatever region your click is enclosed in, holes and all, so writing or doodles inside the outline belong to the box. If the outline has a gap, the Dream tool says so instead of making a box. Boxes are named as you make them: *Box 1* on the top canvas, *Box 1.1* inside it, and so on.

Every canvas keeps its own undo history, and making or removing a box is undoable like any stroke, as is colouring the canvas.

### Keys

Each tool has a one-key shortcut while the canvas has focus: **B** brush, **E** eraser, **S** selection, **A** airbrush, **G** paint bucket, **K** bomb, **L** line, **C** curve, **R** rectangle, **O** ellipse, **U** rounded rectangle, **T** text, **I** eyedropper, **Z** zoom, **D** dream. **X** swaps the ink and background colours.

## Files

Documents save as `.compartment` files, which hold the whole tree of canvases: every canvas's pixels, every box's shape, and where you were looking on each canvas. Opening a PNG, JPEG, GIF, BMP or TIFF starts a new document with that image at the top-left of the canvas. Saving it creates a `.compartment` file; use Export to get a PNG back out.

Inside, a `.compartment` file is a binary property list: `root` is a canvas, and a canvas holds `pixels` (PNG), `frame` (where the bitmap sits in that canvas's coordinates), `canvasColor` (what the endless space around the bitmap is filled with; white for files from 0.1), `view`, and `portals`. Each portal holds its `bounds` on the parent, a zlib-compressed `mask`, the `home` rectangle it shows on its own canvas, a `name`, and its `child` canvas.

## Building

You need the full Xcode installed (it doesn't have to be the selected developer directory; the Makefile finds it). Then:

```sh
make
```

That builds `build/Compartmentalize.app`, installs it to `/Applications`, puts a `compartmentalize` launcher in `~/.local/bin` (`compartmentalize drawing.compartment` opens a file), and launches it.

- `make build` builds the app without installing it.
- `make install` installs the built app and the launcher.
- `make update` quits the running app, removes the installed one, rebuilds from scratch, reinstalls and relaunches.

There's also an end-to-end self test: `make selftest` drives a hidden window through drawing, dreaming, diving, panning, undo and saving, checks the toolbox opens on a click (not a hover or a drag), clicks a tool inside it, double-clicks it like a title bar, folds it, pours the paint bucket into open canvas, prints a line per check, and leaves screenshots in `build/selftest/out`. It runs in light mode with the toolbox unpinned (passed as arguments, so your own settings aren't touched).

## How it works

Paintbrush stored a document as one fixed-size bitmap inside a scroll view. Compartmentalize anchors that bitmap at a point in an unbounded "world" coordinate space and grows it in 512-pixel blocks whenever a tool is about to draw near or beyond its edge. The tools are unchanged: they still draw in bitmap coordinates, and the paint view (`Sources/SWPaintView.m`) converts between screen, world and bitmap coordinates. Growth is capped around the click, so clicking while zoomed far out doesn't allocate a huge empty bitmap.

A document is a tree of `SWLayer`s (`Sources/SWLayer.m`), one per canvas. When you dream a shape, `SWPortal` flood-fills from the click to find the enclosed region, refuses if the fill escapes to the edge of the bitmap, then fills the region's holes so that ink inside the outline is part of the box. The resulting mask decides where the box can be clicked and where its lavender tint is drawn. Each box also has a "home" rectangle on its child canvas, sized to the window when the box was made. Diving zooms the parent's view until the box fills the window, then fades the child canvas in through the box's shape, looking at that home rectangle, so the animation lands exactly where you arrive.

Each canvas has a colour of its own for the space beyond its bitmap. The paint bucket checks whether the clicked region is enclosed; if it isn't, it sets that colour (undoably) as well as filling the bitmap part, so the fill reaches infinitely far.

Only what's on screen is drawn. The paint view (`Sources/SWTileCache.m`) cuts the bitmap and the in-progress stroke buffer into 256-pixel tiles, draws only the tiles in view (skipping empty parts of the stroke buffer), and re-renders a tile only when a tool changes pixels inside it. Panning, zooming and hovering redraw from those tiles without touching the bitmap.

The chrome is `Sources/SWCanvasChrome.m`. The notch is `Sources/SWNotchView.m`: a shape layer whose path is flat on top, curves in at the shoulders and rounds off at the bottom, filled with the opposite of the window's appearance; its contents use the opposite appearance too, and are clipped to the same path. Opening and closing is one ease-out curve, stepped on every screen refresh (macOS 14+; a 120 Hz timer before that), applied to the notch's width, depth, shoulders and corners together. Opening takes 0.3 s and closing 0.22 s; both glide to a stop exactly at their final size, with no overshoot. The tools ride the notch's bottom edge, so they come down with it, and fade in once there's room. Paintbrush's original floating palette is still loaded, because it holds the current tool and colours, but it can never be shown; the toolbar mirrors it.

## Credits and license

Compartmentalize is based on Paintbrush 2.1 by Michael Schreiber and contributors, imported from the project's [SourceForge Subversion repository](https://svn.code.sf.net/p/paintbrush/code/Paintbrush2/branches/2.1) at revision 165. Like Paintbrush, it is free software under the GNU General Public License, version 3 or later; see [COPYING.txt](COPYING.txt).
