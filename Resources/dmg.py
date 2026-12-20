# Settings for dmgbuild (https://dmgbuild.readthedocs.io): the disk image the
# website hands out. Open it and there's the app next to an Applications
# folder, to drag one onto the other. No background picture: Finder's own
# window follows light and dark mode, and a picture wouldn't.
#
# Run by `make dmg`, which passes app (the path of the built app) with -D.
import os.path

app = defines["app"]
name = os.path.basename(app)

format = "UDZO"
files = [app]
symlinks = {"Applications": "/Applications"}
icon = os.path.join(app, "Contents", "Resources", defines.get("icns", "AppIcon.icns"))

default_view = "icon-view"
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
window_rect = ((240, 180), (560, 360))
icon_size = 112
text_size = 13
arrange_by = None
icon_locations = {name: (150, 160), "Applications": (410, 160)}
