# dmgbuild settings. Keep positions in sync with Tools/Installer.swift.
from pathlib import Path
app = Path(defines["app"]).resolve()
files = [str(app)]
symlinks = {"Applications": "/Applications"}
icon = str(app / "Contents/Resources/AirBar.icns")
background = defines["background"]
# Finder includes the 32-point title bar in the saved frame.
window_rect = ((170, 140), (640, 440))
icon_locations = {"AirBar.app": (169, 192), "Applications": (471, 192)}
icon_size = 112
text_size = 14
default_view = "icon-view"
arrange_by = None
show_status_bar = show_toolbar = show_sidebar = show_pathbar = False
format = "UDZO"
compression_level = 9
