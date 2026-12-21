# dmgbuild settings: window, icon positions and background for the Parity installer.
import os
root = os.environ["PARITY_ROOT"]
app = os.path.join(root, "mac", "Parity.app")
format = "UDZO"
files = [app]
symlinks = {"Applications": "/Applications"}
background = os.path.join(root, "mac", "dmg", "background.tiff")
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
window_rect = ((200, 120), (660, 400))
default_view = "icon-view"
icon_size = 128
text_size = 13
icon_locations = {"Parity.app": (180, 190), "Applications": (480, 190)}
