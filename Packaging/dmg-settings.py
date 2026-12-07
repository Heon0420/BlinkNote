import os

app = defines["app"]
files = [app]
symlinks = {"Applications": "/Applications"}
icon_locations = {os.path.basename(app): (165, 185), "Applications": (455, 185)}
background = defines["background"]
window_rect = ((180, 160), (620, 340))
default_view = "icon-view"
icon_size = 104
text_size = 13
arrange_by = None
show_toolbar = False
show_status_bar = False
show_pathbar = False
show_sidebar = False
format = "UDZO"
