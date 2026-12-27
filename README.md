<div align="center">

<img src="assets/compartmentalize.svg" alt="compartmentalize" width="340" />

# compartmentalize

**A paint program where any box you draw can become a whole new canvas.**<br>
*Paintbrush, but infinite, with dreams inside dreams.*

</div>

---

Compartmentalize is a fork of [Paintbrush](https://sourceforge.net/projects/paintbrush/), the classic MS Paint-style bitmap editor for macOS. It keeps Paintbrush's tools and pixel-art feel, wraps them in a full-bleed window with a few quiet, minimal controls, and changes two things:

- **The canvas is infinite.** There is no image size: pan forever and draw anywhere, and the canvas grows wherever you draw.
- **Boxes are doors.** Draw a closed shape, give it "dream layering" with the Dream tool, and click it: the window dives into the box, and you're on a fresh infinite canvas that lives inside it. Boxes inside that canvas lead deeper still. From the outside, a box is just your drawing with a faint lavender tint: what's inside stays inside until you go in.

It's a Mac app first, and what follows describes the Mac. The same boards open on [iPhone and iPad](#iphone-and-ipad) and on [Windows](#windows). It's also [a library](#the-library): a model can read a whole board and draw on one, and another app can show the editor as one element.

## Install

- **Mac** (macOS 13 or later): download [Compartmentalize.dmg](https://compartmentalize.vercel.app/download/Compartmentalize.dmg), open it, and drag the app onto Applications.
- **Windows** (10 or later): download [Compartmentalize-Setup.exe](https://compartmentalize.vercel.app/download/Compartmentalize-Setup.exe) and run it. It installs for you alone, with no administrator prompt, and opens the app. Windows may say it doesn't recognise the app, because it isn't signed with a paid certificate yet: choose **More info**, then **Run anyway**.
- **iPhone and iPad**: from TestFlight.

## The window

There's no title bar or toolbar strip, only the canvas and a few controls on it:

- **The toolbox** is a small notch hanging from the middle of the window's top edge: black in light mode, white in dark mode. Click it and the notch grows down into the full toolbar: the tools as outline icons, the shape style (outline / filled / both, for shape tools), rectangle or freehand selection (for the Selection tool), the stroke width (a menu of line weights), the ink and background colours (two overlapping dots; click one for swatches, Swap Colours and More Colours…), and a pin. It folds back into the notch when the pointer moves away. Pin it, or use View ▸ Keep Tools Visible (**⌥⌘T**), to keep it open. The notch also works like a title bar: drag it (or any empty part of the open toolbar) to move the window, and double-click it for whatever your Mac does on a title-bar double-click (zoom, fill or minimise).
- **The breadcrumbs** at the bottom left show which canvas you're on, as plain text. Click a level to climb back up to it.
- **The layers** and **the zoom** at the bottom right. The layers icon shows the name of the layer you're drawing on once a canvas has more than one; click it for the layers panel. Click the zoom for 100%.
- The pointer turns into a hand over anything you can click.
- Hints and messages appear in a small capsule at the bottom centre, in the same colours as the notch.

It's dark by default. View ▸ Appearance switches between Dark, Light and following the system. A new canvas takes the appearance's colours (pure black with white ink, or pure white with black ink).

## Using it

| To | Do |
|---|---|
| Pan | **⌘-drag** (with any tool), hold **space** and drag, two-finger scroll, or drag with the middle mouse button |
| Zoom | Pinch, **⌘-scroll**, the Zoom tool, or **⌘=** / **⌘-**. Click the zoom % at the bottom right for 100% |
| Make a dream box | Draw a closed outline with any tool (brush, rectangle, ellipse…), pick the **Dream** tool (the box, last in the toolbox, or **D**), and click inside the outline |
| Dive into a box | Click it with the Dream tool, or **⌘-click** it (without dragging) with any tool |
| Come back out | **⌘↑** (Canvas ▸ Go Up a Level), **⇧⌘↑** for the top, or click a level in the breadcrumbs at the bottom left |
| Delete a box | Point at it with the Dream tool and press **Delete** (or **⌥-click** it). Its drawing stays, as a plain shape; its inner canvas goes. Undoable. Deleting or cutting a selection that covers a whole box deletes the box with it |
| Erase quickly | **Right-drag**, whatever tool you're holding: it erases while the button's down, and your tool is back when you let go |
| Select freehand | **Press and hold still** for about half a second with the brush, eraser, line or a shape tool, then drag around what you want: the press turns into a freehand selection (your tool stays chosen). Drag the selection to move it, drag a corner to resize it, drag the round handle above it to rotate it, copy, cut or delete it, and click anywhere else (or press Escape) to drop it and carry on with your tool. Or use the Selection tool, whose lasso option makes plain drags freehand |
| Select a drawing | With the **Selection** tool, click on (or just near) a drawing: everything joined to it is selected, and nothing else. Or press and hold still with the brush and let go without moving |
| Bring in an image | Drag an image file (or an image from another app) onto the canvas: it lands centred where you drop it, at its full size, as a selection you can move or resize. **⌘V** pastes one near the top left of the window |
| Resize an image or selection | Select it with the **Selection** tool (or paste an image), then drag one of its corner handles. Hold **Shift** to keep its proportions |
| Rotate a selection | Drag the round handle above it, round its middle. It catches on the quarter turns; hold **Shift** to turn in steps of 15°. A quarter turn moves the drawing pixel for pixel, and turning it back gives you the drawing exactly as it was |
| Colour the whole canvas | Click open canvas with the **paint bucket**: the colour pours out forever, everywhere the canvas reaches. Inside a closed shape it fills just that shape, as usual |
| Use layers | Click the layers icon at the bottom right (**⌥⌘L**), or use the **Layer** menu. **⌥⌘N** adds a layer above the one you're on; tools draw on the chosen layer only. The eye hides or shows a layer, a click chooses it, a double-click renames it. Below the list: new, duplicate (**⌘J**), move up / down (**⌘]** / **⌘[**), merge down (**⌘E**) and delete. **⌥⌘]** / **⌥⌘[** choose the layer above or below |
| Export what you drew | File ▸ Export Canvas as PNG… (**⇧⌘E**) saves the current canvas as you see it (its visible layers), cropped to what's drawn on it |

A dream box is whatever region your click is enclosed in, holes and all, so writing or doodles inside the outline belong to the box. If the outline has a gap, the Dream tool says so instead of making a box. Boxes are named as you make them: *Box 1* on the top canvas, *Box 1.1* inside it, and so on.

Every canvas keeps its own undo history, and making or removing a box is undoable like any stroke, as is colouring the canvas. Undo goes back as far as you like: a step keeps only what it changed. (Preferences can set a limit.)

### Layers

Each canvas has its own layers. The bottom one, **Background**, is the canvas itself: opaque, and the colour of the canvas where nothing's drawn. It can't be deleted or moved, and new layers go above it, clear. On a layer, the eraser makes pixels clear again, so you see through to what's below, and lifting a selection leaves a clear hole. The paint bucket and the Dream tool go by what you see, across all the visible layers: an outline on one layer can be filled on another, or become a dream box, and pouring the bucket into open canvas colours the paper whichever layer you're on. The eyedropper picks the colour you see. You can't draw on a hidden layer (you'd be drawing blind); you'll get a message instead. Every layer change is undoable, and undoing a stroke puts it back on the layer it was drawn on, whichever layer is chosen now.

### Objects

An object is a drawing you can use in as many places as you like, at any depth, and change everywhere at once. Select a drawing and press **⇧⌘O** (Edit ▸ Make Object), or click the shapes icon (bottom right, left of the people icon) and **Make object**: the selection becomes an object, and what was on the canvas becomes its first copy. The shapes popover lists your objects; click one to put a copy in the middle of the view. ⌘C on a picked copy and ⌘V anywhere, in any box, does the same.

Click a copy, with any drawing tool, to pick it: drag to move it, drag a corner handle to resize it (it keeps its shape; Edit ▸ Object at Its Own Size undoes that), drag the round handle above it to rotate it (**Shift** for steps of 15°; Edit ▸ Straighten Object undoes that), **Delete** to remove it, Esc or a click elsewhere to let go. **⇧-click** picks more copies, and they move, copy and delete together. A selection (rectangle, freehand, a press-and-hold, or ⌘A) takes in the copies whose middles are inside it: with drawing in it too, moving, resizing or rotating the selection carries them along (they go round with it and turn as far), and copy and paste brings both back, in place round each other; with only copies in it, it picks them. **⌘-click** a copy to see everywhere the object is used: the view zooms out into a grid of square cutouts, one per copy, from every canvas it's on. Click a cutout to go there.

Objects and boxes can be renamed: right-click an object in the shapes popover ▸ Rename, or pick a copy and choose Edit ▸ Rename…; inside a box, double-click its name at the bottom left (or Edit ▸ Rename…). File ▸ Rename… renames the board.

Hover an object in the popover and click its pencil (or right-click ▸ Edit) to draw on it alone, on a blank canvas of its own. **Done** (top left, or ⌘↑) puts it back, and every copy changes. Right-click ▸ Delete removes the object and all its copies. All of it is undoable.

Copies float above the canvas's layers, so drawing on any layer goes under them.

### Drawing together

A board can be shared live with friends, on their own Macs, with no account and no server in between: your copy of the app hosts it. Click the people icon (bottom right, left of the layers) and **Share this board**. You get an invite link (`compartment://join/…`) to copy and send. Whoever opens it, or pastes it into **Paste an invite link** in the same popover (File ▸ Join Shared Board…, ⇧⌘J), gets the board in a window of their own. From then on everyone draws on it together: strokes, fills, layers, colours and dream boxes, at every depth. The people icon shows how many are on the board, and the popover lists them.

Friends on the same network can always join. Friends elsewhere can join if your router lets them in: when you share, the app asks the router to forward a port (UPnP or NAT-PMP, which most home routers have on), and the popover says whether that worked. It won't work behind a carrier-grade NAT or with those turned off; then it's the same network only, or a VPN such as Tailscale (its address goes in the invite too). The board is only reachable while you're sharing it, and **Stop sharing** (or closing the window) ends it for everyone. Everyone keeps their copy. A guest's **Leave** does the same for them.

Undo stays your own: it takes back your strokes, not someone else's that landed since.

### Cloud boards (Sync)

With a Compartmentalize account and a Sync subscription ($2.99 a month or $24 a year, on the [website](web/)), a board can live in the cloud instead of on one Mac. In the people popover, **Save to cloud** puts the board up (signing you in first: Sign in with Apple, or a code by email, in a browser sheet). From then on it's kept in step: open it on another Mac with File ▸ Open from Cloud, and whatever you draw on one shows up on the other a moment later. The popover shows the board's name and whether it's **Synced**, **Syncing…** or **Offline** (changes made offline go up when you're back).

A cloud board also has an invite link (`https://…/join/…`). Friends who open it sign in with a free account and get the board in File ▸ Open from Cloud too; they don't need Sync themselves, as long as the board's owner has it. Unlike a peer-to-peer board, nobody has to keep a Mac on for the others to keep drawing.

A cloud board doesn't ask to be saved when you close it; **Stop syncing** keeps the window as a local copy.

### Your Mac's boards on your iPhone

Your iPhone or iPad can show the boards on your Mac and open them, with no account and nothing in between. On the Mac, choose File ▸ Connect iPhone… and point the phone's camera at the code in the window (or copy the link and paste it on the phone under ⋯ ▸ Connect to a Mac). You do this once. From then on, whenever the Mac app is open and the phone can reach the Mac (the same Wi‑Fi, or from anywhere through a VPN such as Tailscale that both are on), the phone's list of boards has a section called **On *your Mac's name*** with every `.compartment` file in your home folder, newest first, each with its picture.

Tapping one opens the Mac's own file, not a copy. What you draw on the phone is in the file on the Mac a moment later, and if the board is open in a window on the Mac you see each other's strokes as they land. The Mac doesn't put up a window for a board the phone opened; it saves it as the phone changes it and puts it away when the phone leaves.

The first time, iOS asks whether the app may find devices on your local network, and macOS may ask about the folders the boards are in (Documents, Desktop, Downloads): both have to be allowed. A Mac that's asleep, closed or out of the phone's reach shows as out of reach, with its boards dimmed. The code carries the Mac's addresses, which is how a phone on another network finds it over a VPN; without one, it's the same network only. **Forget iPhones** in the Mac's window makes a new code, so every phone has to scan again; ⋯ ▸ Macs on the phone forgets a Mac. Nothing listens on the Mac until the first time you open that window.

### iPhone and iPad

The same boards on a phone or tablet, from TestFlight. One finger or the Pencil draws; two fingers pan and pinch to zoom; a two-finger tap undoes, three redoes. Tap a box to dive in; the back button (top left) comes back out, and its menu jumps up any number of levels or renames the box you're in. Hold still while drawing for a freehand selection; it takes in the objects inside it. Tap an object to pick it: drag it, drag a corner to resize it, drag the round handle above it to rotate it, or use the bar above the tools (Uses, Copy, Delete, and ⋯ for Rename, Edit Drawing, Actual Size and Straighten). A selection has the same round handle. Boards live in the app's folder in Files (`.compartment`, the same files as the Mac's), and cloud boards open on both. A phone can't host a peer-to-peer board, but joins one, syncs cloud boards like the Mac, and opens [the boards on your Mac](#your-macs-boards-on-your-iphone).

### Windows

The Windows app is a separate program (in `windows/`) that opens and saves the same `.compartment` files, pixel for pixel, and looks and works like the Mac's: the notch toolbox at the top, the path of boxes at the bottom left, layers and zoom at the bottom right. Double-click a board to open it.

What's in it: the infinite canvas; the brush, eraser, airbrush, paint bucket (pour it into open canvas and it colours the whole canvas), eyedropper, line, rectangle, rounded rectangle and ellipse (outline, filled or both), zoom, and the Dream tool; diving into boxes and back out; layers (new, duplicate, hide, rename, reorder, merge down, delete); rectangle selections you can move, resize by a corner, rotate by the round handle, copy, cut, paste and delete; images dropped or pasted in; unlimited undo on every canvas; Export as PNG; dark and light boards.

Where the Mac says **⌘**, Windows says **Ctrl**: **Ctrl-click** a box to dive in, **Ctrl+↑** to come back out, **Ctrl-drag** (or space-drag, or the middle button) to pan, **Ctrl+scroll** or a pinch to zoom. Right-drag erases, as on the Mac. The menu (top left) has New, Open, Save, Export, and Dark or Light for new boards. The top edge of the window moves it.

Not in it yet: objects (boards that have them open and save with them intact, and their copies are drawn, but can't be picked or changed), drawing together and cloud boards, freehand and press-and-hold selections, and the curve, text and bomb tools.

### Keys

Each tool has a one-key shortcut while the canvas has focus: **B** brush, **E** eraser, **S** selection, **A** airbrush, **G** paint bucket, **K** bomb, **L** line, **C** curve, **R** rectangle, **O** ellipse, **U** rounded rectangle, **T** text, **I** eyedropper, **Z** zoom, **D** dream. **⌥↑** and **⌥↓** adjust the stroke width. **X** swaps the ink and background colours. **⌥⌘L** toggles the layers panel. **Delete** deletes the selection, the picked object, or the box under the pointer. **⇧⌘O** makes an object from the selection; **⌘-click** an object to see everywhere it's used.

The brush keeps the normal pointer; its tip is where the ink goes.

When the window isn't the focused one, the first click only brings it forward; it doesn't draw. (You can still drag the window by the notch straight away.)

## The library

`lib/` is Compartmentalize as a library, in TypeScript with nothing native in it: the board itself, a way for a model to see a board and draw on one, and the editor as one element another app can show. The Windows app is built on it. It needs [Bun](https://bun.sh) to build and test; what it builds runs in any browser or webview, and under Node.

### For agents: seeing a board

A board is hard on a model in three ways. Its canvases are mostly blank paper. What's inside a box can't be seen from outside it. And a big drawing handed over whole is shrunk until the writing can't be read. So a board is given as words first and pictures second:

```sh
cd lib && bun install
bun src/cli.ts outline Architecture.compartment       # what's on it, in words
bun src/cli.ts pack Architecture.compartment -o out   # board.md + a picture of every canvas
bun src/cli.ts look Architecture.compartment --in "Box 3" --at 240,1960,600,200 -o part.png
```

- **The outline** lists every canvas, its boxes (and whether each has a canvas inside), the objects placed on it by name, the separate things drawn on it, and what its pictures cost in tokens. Object, box and layer names are exact text, read from the file.
- **Pictures** are made without a window: the visible layers and the placed objects, cropped to the drawing, converted to screen colours. Each is as small as its writing still reads. The pen's width is measured from the drawing, and a picture is shrunk until its lines are about a pixel and a half wide, no further. A canvas too big for one picture at that size is cut into overlapping pieces.
- **Boxes are outlined and named** on the pictures (in red, beside the box, where the tag hides the least drawing), so a model can tell which drawn shape leads to which canvas.
- **`look`** shows any rectangle of any canvas at full size, for what's too small to make out.

Tried on a real hand-drawn architecture board (6 canvases, 24 objects, labels in English and Korean), with a fresh Claude Opus 5.5 in Claude Code answering the same eight questions each time, one run each:

| What the model was given | Canvases it saw | Questions right | Pictures |
| --- | --- | --- | --- |
| The top canvas exported as one picture | 1 of 6 | 2 of 8 | 4,761 tokens |
| The outline and the small pictures (`board_see`) | 6 of 6 | 8 of 8 | 3,086 tokens |
| The same, free to look closer (`board_look`) | 6 of 6 | 8 of 8 | 3,086, then nine closer looks |

Full size for the same board would be 24,436 tokens. The writing was read without a mistake at the small size; what the model couldn't make out there was where some long, thin curved arrows end. This is one board and one run each, so take it as a first reading, not a benchmark.

### For agents: drawing on one

```sh
echo '[{"do":"box","at":[80,140,260,110],"label":"API"},
       {"do":"arrow","from":[344,195],"to":[472,195]},
       {"do":"enter","box":"API"},
       {"do":"text","at":[-200,-100],"text":"what happens on POST /pay"}]' | bun src/cli.ts draw new.compartment -
```

Steps are plain JSON: `line`, `arrow`, `path`, `rect`, `ellipse`, `text` (block letters from a built-in 5×7 alphabet), `fill`, `erase`, `box` (a rectangle with a label that becomes a dream box, or the closed shape round a point), `rename`, `enter`, `leave`, `goto`, `layer`, `undo`, `redo`. Places are canvas pixels, the same numbers the outline and the pictures give. It stops at the first step that can't be done and says why; everything drawn can be undone. The file is one the Mac, iPhone and Windows apps open.

### In a harness

`bun src/cli.ts mcp` serves four tools over the Model Context Protocol on stdin and stdout: `board_outline`, `board_see` (the whole board at once), `board_look` and `board_draw`. For Claude Code:

```json
{ "mcpServers": { "compartmentalize": { "command": "bun", "args": ["/path/to/compartmentalize/lib/src/cli.ts", "mcp"] } } }
```

From code, the same things are a `Session`:

```ts
import { Session } from 'compartmentalize';

const session = Session.open(bytes);          // or Session.blank('dark')
console.log(session.outlineText('Architecture'));
const { text, pictures } = session.pack();    // words, and a PNG of every canvas
session.act([{ do: 'enter', box: 'Box 3' }, { do: 'text', at: [0, 0], text: 'reviewed' }]);
const png = session.look({ at: { x: 0, y: 0, w: 400, h: 200 } })!.png;
const saved = session.save();                 // a .compartment file's bytes
```

### In another app: the editor

The editor is one element, `<compartment-board>`. Its styles and listeners stay inside it (a shadow root), it draws on a plain 2D canvas, and it lets go of everything when it's taken out of the page.

```ts
import { defineCompartmentBoard } from 'compartmentalize/editor';

defineCompartmentBoard();
const board = document.createElement('compartment-board');
board.setAttribute('embedded', '');           // no New, Open or Save As of its own
panel.append(board);                          // it fills whatever it's put in
board.load(bytes, 'Architecture.compartment', path);
board.host = { write: (path, bytes) => myAppWritesTheFile(path, bytes) };   // Ctrl+S ends up here
board.addEventListener('change', (e) => console.log(e.detail));            // { name, dirty, revision }
```

- Keys go to the board only while it has focus (a press on it gives it focus), and it calls `preventDefault()` on the ones it handles. Typing in the app's own fields never reaches it.
- `board.bytes()` is the board as a file at any moment; `board.saved()` tells it the app saved it some other way.
- `--compartment-font` sets its font; the rest of its look follows the paper of the canvas it's showing, as in the apps.
- With the `page` attribute instead, it's the whole page and owns the page's keyboard and title: that's the Windows app.

To take it into another project, build it once (`make build` in `lib/` makes `dist/index.js`, `dist/editor.js` and their types, with nothing left to install) and depend on the folder: `"compartmentalize": "file:../compartmentalize/lib"`. `lib/demo/index.html` is a small pretend app with a board in a panel, to try it in a browser (`make demo` in `lib/`).

## Files

Opening a file while an untitled window with nothing on it is open (nothing drawn, or everything erased again) puts the file in that window's place instead of opening another one.

Selections carry just the ink: moving one leaves the canvas behind, so drawings can overlap without a block of canvas covering what's underneath, and the spot it came from goes back to plain canvas. The selection options in the toolbox have a toggle (ink only, on by default) if you want to take the canvas along instead.

Documents save as `.compartment` files, which hold the whole tree of canvases: every canvas's pixels, every box's shape, and where you were looking on each canvas. Opening a PNG, JPEG, GIF, BMP or TIFF starts a new document with that image at the top-left of the canvas. Saving it creates a `.compartment` file; use Export to get a PNG back out.

Inside, a `.compartment` file is a binary property list with `format`, `version`, and `root` (the top-level canvas). Each canvas holds `pixels` (PNG; the Background layer), `layers` (the layers above it, bottom first, each with `pixels`, `name` and `visible`), `backgroundName`, `backgroundVisible`, `activeLayer`, `nextLayerNumber`, `nextPortalNumber`, `frame` (where the bitmap sits in that canvas's coordinates), `canvasColor` (what the endless space around the bitmap is filled with; white for files from 0.1), `view`, and `portals`. Each portal holds its `bounds` on the parent, a zlib-compressed `mask` (with `maskCompressed`), the `home` rectangle it shows on its own canvas, a `name`, an `id`, and its `child` canvas. Layers above the Background have an `id` too (the Background is always `bg`); shared boards find layers and boxes by them. Each canvas also lists its object copies in `instances` (each with an `id`, the `object` it's a copy of, `x`, `y` for its top-left corner on that canvas before any turning, `scale` when it isn't shown at the drawing's own size, and `rotation`, in radians clockwise about its middle, when it's turned), and the top canvas holds the objects themselves in `objects` (each with an `id`, a `name` and its `pixels` as PNG) and `nextObjectNumber`.

## The website

`web/` is the website: the landing page, sign-in, the account page (subscribing and managing Sync through Stripe), invite links, and the API the app syncs cloud boards through. It's a Next.js app on Vercel with a Postgres database; see [web/README.md](web/README.md).

## Building

You need the full Xcode installed (it doesn't have to be the selected developer directory; the Makefile finds it). Then:

```sh
make
```

That builds `build/Compartmentalize.app`, installs it to `/Applications`, puts a `compartmentalize` launcher in `~/.local/bin` (`compartmentalize drawing.compartment` opens a file), and launches it.

- `make build` builds the app without installing it.
- `make install` installs the built app and the launcher.
- `make update` quits the running app, removes the installed one, rebuilds from scratch, reinstalls and relaunches.
- `SYNC_SERVER=https://…` (on any of these) builds the app for another copy of the website; the `SyncServer` default overrides it at run time (`defaults write dev.justin06lee.compartmentalize SyncServer http://localhost:3000`). Tokens only ever go to `https` servers or this Mac.

There's also an end-to-end self test: `make selftest` drives a hidden window through drawing, dreaming, diving, panning, undo and saving, layers (drawing, hiding, undoing across layers, erasing to clear, merging, saving), a press-and-hold freehand selection, a right-drag eraser, deleting a box, objects (making one, placing copies inside a box, the uses grid, editing, dragging, deleting, copy and paste, saving, syncing; ⇧-click and selections picking several, dragging them together, resizing by a corner, turning by the round handle, a selection carrying drawing and copies as one undo, turning a selection and what's in it, pasting groups, renaming objects and boxes), checks the toolbox opens on a click (not a hover or a drag), clicks a tool inside it, double-clicks it like a title bar, folds it, pours the paint bucket into open canvas, shares the board with a second window in the same process over loopback (joining, a wrong invite turned away, strokes and layers going both ways, both painting the same pixels at once, undo that leaves the other's work alone, a deleted box coming back with its insides, leaving), links a pretend phone to it (the code in the Connect iPhone window, a wrong code turned away, the list of boards, a picture, a board opened with no window, a stroke saved to its file, the window appearing when the board is then opened on the Mac), prints a line per check, and leaves screenshots in `build/selftest/out`. It runs in light mode with the toolbox unpinned under a dedicated test bundle ID (`dev.justin06lee.compartmentalize.selftest`), so your own preferences aren't touched.

`make cloudtest` tests cloud boards end to end without touching anything real: it starts a throwaway Postgres, builds and starts the website against it, makes a subscribed test account, and runs the self-test's cloud part (saving a board, opening it in a second window, strokes and layers both ways, both painting at once, a 9 MB change sent in pieces, undo, reopening from the snapshot), then stops and deletes it all. It needs `postgresql@17` from Homebrew and bun.

The iPhone and iPad app is in `ios/`: `make` there (or `make ios` here) archives it, signs it for the App Store, uploads it and gives it to the internal TestFlight group; `make check` there runs its UI tests on a simulator, and `make linkcheck` there links a simulated phone to a test copy of the Mac app (no window comes forward, and nothing is said on the network): the phone lists the Mac's board, opens it and draws, and the stroke has to be in the Mac's file. It needs XcodeGen and the App Store Connect API key in `~/.appstoreconnect/private_keys`.

The library is in `lib/` and needs [Bun](https://bun.sh): `make` there (or `make lib` here) checks its types and runs its tests (the file format, the tools, the outline and pictures, an agent drawing, the harness tools); `make build` there makes `dist/`.

The Windows app is in `windows/` and needs Bun too: `make` there (or `make windows` here) runs the library's tests and then the app itself, driven by the mouse and keyboard without showing a window, including once as a panel inside another page. The installer is built by GitHub Actions on a real Windows machine (`.github/workflows/windows.yml`), which also runs the app there, installs it, opens a Mac-made board with the installed copy, and keeps the installer and screenshots; a version tag (`v…` or `windows-v…`) puts the installer on that version's GitHub release, which is where the website's Windows button points.

## How it works

Paintbrush stored a document as one fixed-size bitmap inside a scroll view. Compartmentalize anchors that bitmap at a point in an unbounded "world" coordinate space and grows it in 512-pixel blocks whenever a tool is about to draw near or beyond its edge. The tools are unchanged: they still draw in bitmap coordinates, and the paint view (`Sources/SWPaintView.m`) converts between screen, world and bitmap coordinates. Growth is capped around the click, so clicking while zoomed far out doesn't allocate a huge empty bitmap.

A document is a tree of `SWLayer`s (`Sources/SWLayer.m`), one per canvas. When you dream a shape, `SWPortal` flood-fills from the click to find the enclosed region, refuses if the fill escapes to the edge of the bitmap, then fills the region's holes so that ink inside the outline is part of the box. The resulting mask decides where the box can be clicked and where its lavender tint is drawn. Each box also has a "home" rectangle on its child canvas, sized to the window when the box was made. Diving zooms the parent's view until the box fills the window, then fades the child canvas in through the box's shape, looking at that home rectangle, so the animation lands exactly where you arrive.

Each canvas has a colour of its own for the space beyond its bitmap. The paint bucket checks whether the clicked region is enclosed; if it isn't, it sets that colour (undoably) as well as filling the bitmap part, so the fill reaches infinitely far.

A canvas's pixels are a stack of same-sized bitmaps (`SWPaintLayer` in `Sources/SWImageDataSource.m`), which grow together. The tools draw into whichever is chosen, exactly as Paintbrush's tools drew into its one bitmap; the paint view composites the visible layers bottom up, with a tool's in-progress stroke drawn just above the chosen layer. Each undo snapshot remembers which layer it was taken from.

Only what's on screen is drawn. The paint view (`Sources/SWTileCache.m`) cuts each layer and the in-progress stroke buffer into 256-pixel tiles, draws only the tiles in view (skipping empty parts of the stroke buffer), and re-renders a tile only when a tool changes pixels inside it. Panning, zooming and hovering redraw from those tiles without touching the bitmap.

Shared boards (`Sources/SWShareSession.m`) run over plain TCP between the app copies (Network.framework). The host listens, maps the port on the router (`Sources/SWPortMapper.m`: NAT-PMP, then UPnP IGD) and puts its addresses and a fresh 128-bit secret into the invite. Each link (`Sources/SWShareConnection.m`) starts with both sides sending a random nonce; session keys come from the secret and both nonces (HKDF-SHA256), and every frame is encrypted with AES-256-CTR and authenticated with HMAC-SHA256 over a running sequence number. Without the secret, the first frame fails its check and the link closes. `Sources/SWBoardSync.m` keeps a copy of what was last sent for every layer. A moment after you draw, it compares the board with that copy and sends what changed as "ops": the changed pixels, in 64-pixel tiles of world space (untouched canvas travels as 0, so each Mac shows its own paper colour), plus layer, box and canvas-colour changes, all addressed by id. The host applies everyone's ops in the order they arrive and passes them on; that order is the board's. A guest's own ops stay pending until the host confirms them, and are re-applied over anything from others that the host put first, so every copy ends up identical, even when two people paint the same pixels at once. Ops from others also go into your undo snapshots, so undo only ever takes back your own changes.

The link between a phone and a Mac (`Sources/SWMacLink.m`, shared by both apps) reuses the same pieces. The Mac makes a 128-bit secret once and shows it as a QR code (`compartment://mac/<secret>?name=<the Mac>`); it's kept in the keychain on both sides. The Mac then says it's there over Bonjour (`_compartment._tcp`) under a name made by hashing the secret, so the name gives nothing away; the phone looks for that name, and at the same time tries the addresses the code carries (`&port=…&at=…`: the Mac's own, on a port made from the secret so it's the same every launch; the Mac's hello repeats them, so the phone's copy stays current), which is what reaches a Mac on another network through a VPN. Those addresses lead to a plain socket (`Sources/SWFrontDoor.m`) that passes each connection through to the app's listener over loopback, and shared boards are reached the same way: a Network.framework listener ties a connection to the interface it arrived on, and on a VPN's interface a connection to the Mac's own VPN address never finished opening. Whichever way answers first, it connects with the same encrypted link a guest uses, keyed by the secret, so a device without it is turned away at the first frame. Over it the phone asks for the list (the Mac finds its boards with Spotlight, and adds what's open and what was open lately), a small picture of each (kept on the phone per version of the board), and to open one. Opening is sharing: the Mac opens the board with no window, shares it without opening a port on the router and sends back the invite, and the phone joins as a guest. That's why a phone's strokes end up in the Mac's file, and why a board that's also open in a window on the Mac just works. The Mac saves a windowless board as the phone changes it and closes it 20 seconds after the phone leaves; a board with a window is left to you.

Cloud boards reuse all of that. `Sources/SWCloudLink.m` stands in for the link to a host, and the session treats it as one, as a guest: the server keeps each board's changes in one numbered line, the way a host orders them. Each batch of ops goes up as its own request (one at a time, so they keep their order, and split by tile into pieces under the server's 4 MB limit), tagged with a random id for this window and a batch number. A long poll fetches everything after the last number seen: batches from anyone else come in as ops, your own as confirmations. Opening a board downloads its snapshot (the whole `.compartment` archive as of some number, in 3 MB parts) and then the changes after it. Every 200 changes, and when you stop syncing, a copy with nothing pending puts the board up as the new snapshot, so later arrivals don't replay everything. Sign-in (`Sources/SWAccount.m`) runs on the website in an `ASWebAuthenticationSession`: the site hands back a one-time code on `compartment://auth`, the app trades it for a long-lived token, and keeps that in the login keychain.

Objects (`Sources/SWObject.m`) are clear bitmaps trimmed to their ink, kept in a library on the top canvas. A copy is just a pointer to an object and a whole-pixel spot on one canvas; each canvas draws its copies over its layers, from the object's one bitmap, so a change to the object shows in every copy at once. Clicking finds a copy by its ink (with a few pixels' slack), not its rectangle. Editing (`Sources/SWDocument+Objects.m`) opens a throwaway canvas with the drawing on a layer; Done flattens what's visible, trims it again, and shifts every copy by however much the trim moved its corner, so nothing jumps. The uses grid (`Sources/SWObjectUses.m`) renders a square of each canvas around each copy and lays them out over the window. On shared and cloud boards, objects travel as `obj` ops (the whole drawing, sent when it's made or changed) and copies as `inst+`, `inst@` and `inst-` (with `s`, the size, when it isn't 1, and `r`, the turn, when it isn't 0), always ahead of anything that uses them; a renamed box goes as `box@`. A copy can be turned about its middle: its `rotation` is applied when it's drawn and undone when it's clicked, so its pixels are never resampled. A drawn selection is different: turning it resamples its pixels, so `Sources/SWSelectionTool.m` keeps them as they were before the first turn and always turns from those. Which copies are picked, and dragging, resizing, turning or carrying them along with a drawn selection, is `Sources/SWObjectSelection.m`, shared by the Mac and iOS canvases; a selection posts `SWSelectionWillSettleNotification` as it's put down so the copies it carried settle in the same undo step.

The chrome is `Sources/SWCanvasChrome.m`, and the layers panel `Sources/SWLayersPanel.m`. The icons (`Sources/SWIcons.m`) are outline drawings from [Lucide](https://lucide.dev), plus a few drawn in the same style (the shape tools and shape styles), rendered by a small SVG path reader so they're crisp at any size and take the toolbar's colour. The notch is `Sources/SWNotchView.m`: a shape layer whose path is flat on top, curves in at the shoulders and rounds off at the bottom, filled with the opposite of the window's appearance; its contents use the opposite appearance too, and are clipped to the same path. Opening and closing is one ease-out curve, stepped on every screen refresh (macOS 14+; a 120 Hz timer before that), applied to the notch's width, depth, shoulders and corners together. Opening takes 0.3 s and closing 0.22 s; both glide to a stop exactly at their final size, with no overshoot. The tools ride the notch's bottom edge, so they come down with it, and fade in once there's room. Tool selection, stroke width and colours live in `SWToolboxController`, a lightweight state model with no hidden panel, which the toolbar mirrors.

The library (`lib/`) is the board written again from the file format up, in TypeScript, since the Mac's drawing code is AppKit. `lib/src/core/` is the board with no window attached: the property-list reader and writer (`bplist.ts`), the canvases, boxes and file layout (`board.ts`), the hard-edged tools, flood fills and selections (`raster.ts`), and undo that keeps the 64-pixel tiles a step touched (`undo.ts`). Pixels stay in the Mac's Generic RGB, as they are in the file, and are turned into the screen's sRGB only when drawn (`color.ts`); PNGs are written with a small colour profile of our own that says exactly what Apple's Generic RGB profile says, which the Mac reads without changing a value (checked against all 16.7 million colours). `lib/src/see/` is a board put in front of a model: `picture.ts` composites a canvas with its placed objects and shrinks it by averaging, `outline.ts` measures the pen and finds the separate things drawn (drawn cells of 8 pixels, joined when they're within 32), `pack.ts` puts the words and pictures together, and `font.ts` is the 5×7 alphabet the tags and an agent's writing use. `lib/src/act/session.ts` is an agent's hands, and `lib/src/mcp.ts` the same as tools. `lib/src/editor/` is the editor: `element.ts` is `<compartment-board>` (the keyboard, files, and what the app around it provides), `render.ts` keeps each layer as 256-pixel tiles and draws the dive, `view.ts` turns the mouse into strokes, `chrome.ts` is the notch and the corners.

The Windows app (`windows/`) is that element as a whole page, in Electron: `windows/src/app/main.ts` joins it to the window, and `windows/src/electron/` is the window, its file dialogs and the installer's file association.

## Credits and license

Compartmentalize is based on Paintbrush 2.1 by Michael Schreiber and contributors, imported from the project's [SourceForge Subversion repository](https://svn.code.sf.net/p/paintbrush/code/Paintbrush2/branches/2.1) at revision 165. Like Paintbrush, it is free software under the GNU General Public License, version 3 or later; see [COPYING.txt](COPYING.txt).

The toolbar and panel icons are from [Lucide](https://lucide.dev) (ISC License; some from Feather, MIT License); see [Resources/LICENSE-Lucide.txt](Resources/LICENSE-Lucide.txt).
