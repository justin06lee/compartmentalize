<div align="center">

<img src="assets/compartmentalize.svg" alt="compartmentalize" width="340" />

# compartmentalize

**A Mac paint program where any box you draw can become a whole new canvas.**<br>
*Paintbrush, but infinite, with dreams inside dreams.*

</div>

---

Compartmentalize is a fork of [Paintbrush](https://sourceforge.net/projects/paintbrush/), the classic MS Paint-style bitmap editor for macOS. It keeps Paintbrush's tools and pixel-art feel and changes two things:

- **The canvas is infinite.** There is no image size: pan forever and draw anywhere, and the canvas grows wherever you draw.
- **Boxes are doors.** Draw a closed shape, give it "dream layering" with the Dream tool, and click it: the window dives into the box, and you're on a fresh infinite canvas that lives inside it. Boxes inside that canvas lead deeper still. Back on the outside, each box shows a faint live preview of the world inside it.

It needs macOS 13 or later.

## Using it

| To | Do |
|---|---|
| Pan | Hold **space** and drag, two-finger scroll, or drag with the middle mouse button |
| Zoom | Pinch, **⌘-scroll**, the Zoom tool, or **⌘=** / **⌘-**. Click the zoom % at the bottom right for 100% |
| Make a dream box | Draw a closed outline with any tool (pencil, rectangle, ellipse…), pick the **Dream** tool (bottom of the toolbox, or Canvas ▸ Dream Tool), and click inside the outline |
| Dive into a box | Click it with the Dream tool, or **⌘-click** it with any tool |
| Come back out | **⌘↑** (Canvas ▸ Go Up a Level), **⇧⌘↑** for the top, or click a level in the breadcrumbs at the bottom left |
| Turn a box back into a plain shape | **⌥-click** it with the Dream tool (undoable) |
| Export what you drew | File ▸ Export Canvas as PNG… (**⇧⌘E**) saves the current canvas, cropped to what's drawn on it |

A dream box is whatever region your click is enclosed in, holes and all, so writing or doodles inside the outline belong to the box. If the outline has a gap, the Dream tool says so instead of making a box. Boxes are named as you make them: *Box 1* on the top canvas, *Box 1.1* inside it, and so on.

Every canvas keeps its own undo history, and making or removing a box is undoable like any stroke.

## Files

Documents save as `.compartment` files, which hold the whole tree of canvases: every canvas's pixels, every box's shape, and where you were looking on each canvas. Opening a PNG, JPEG, GIF, BMP or TIFF starts a new document with that image at the top-left of the canvas. Saving it creates a `.compartment` file; use Export to get a PNG back out.

Inside, a `.compartment` file is a binary property list: `root` is a canvas, and a canvas holds `pixels` (PNG), `frame` (where the bitmap sits in that canvas's coordinates), `view`, and `portals`. Each portal holds its `bounds` on the parent, a zlib-compressed `mask`, the `home` rectangle it shows on its own canvas, a `name`, and its `child` canvas.

## Building

You need the full Xcode installed (it doesn't have to be the selected developer directory; the Makefile finds it). Then:

```sh
make
```

That builds `build/Compartmentalize.app`, installs it to `/Applications`, puts a `compartmentalize` launcher in `~/.local/bin` (`compartmentalize drawing.compartment` opens a file), and launches it.

- `make build` builds the app without installing it.
- `make install` installs the built app and the launcher.
- `make update` quits the running app, removes the installed one, rebuilds from scratch, reinstalls and relaunches.

There's also an end-to-end self test: `make selftest` drives a hidden window through drawing, dreaming, diving, panning, undo and saving, prints a line per check, and leaves screenshots in `build/selftest/out`.

## How it works

Paintbrush stored a document as one fixed-size bitmap inside a scroll view. Compartmentalize anchors that bitmap at a point in an unbounded "world" coordinate space and grows it in 512-pixel blocks whenever a tool is about to draw near or beyond its edge. The tools are unchanged: they still draw in bitmap coordinates, and the paint view (`Sources/SWPaintView.m`) converts between screen, world and bitmap coordinates. Growth is capped around the click, so clicking while zoomed far out doesn't allocate a huge empty bitmap.

A document is a tree of `SWLayer`s (`Sources/SWLayer.m`), one per canvas. When you dream a shape, `SWPortal` flood-fills from the click to find the enclosed region, refuses if the fill escapes to the edge of the bitmap, then fills the region's holes so that ink inside the outline is part of the box. The resulting mask decides where the box can be clicked and where its preview and lavender tint are drawn. Each box also has a "home" rectangle on its child canvas, sized to the window when the box was made. Diving zooms the parent's view until the box fills the window, then dissolves into the child canvas looking at that home rectangle, so the preview, the animation and the destination line up.

## Credits and license

Compartmentalize is based on Paintbrush 2.1 by Michael Schreiber and contributors, imported from the project's [SourceForge Subversion repository](https://svn.code.sf.net/p/paintbrush/code/Paintbrush2/branches/2.1) at revision 165. Like Paintbrush, it is free software under the GNU General Public License, version 3 or later; see [COPYING.txt](COPYING.txt).
