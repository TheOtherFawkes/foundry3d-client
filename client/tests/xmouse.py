# Moves the mouse and presses keys through the X server, as a hand would, so that the
# window manager gets them first (tests/place_check.gd, needs python3-xlib):
#   xmouse.py move 100 200 down 1 up 1 key Alt_L press / key Alt_L release
import sys
import time
from Xlib import X, XK, display
from Xlib.ext import xtest

d = display.Display()
a = sys.argv[1:]
while a:
    what = a.pop(0)
    if what == "move":
        xtest.fake_input(d, X.MotionNotify, x=int(a.pop(0)), y=int(a.pop(0)))
    elif what in ("down", "up"):
        xtest.fake_input(d, X.ButtonPress if what == "down" else X.ButtonRelease, int(a.pop(0)))
    elif what == "key":
        code = d.keysym_to_keycode(XK.string_to_keysym(a.pop(0)))
        xtest.fake_input(d, X.KeyPress if a.pop(0) == "press" else X.KeyRelease, code)
    d.sync()
    time.sleep(0.05)
