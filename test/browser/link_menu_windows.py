"""Exercise the shared hyperlink menu with Win32 mouse input and headed Chrome."""
import ctypes
from ctypes import wintypes
import functools
import http.server
import io
from pathlib import Path
import sys
import threading
import time

from PIL import Image
from playwright.sync_api import sync_playwright

user = ctypes.windll.user32
user.SetProcessDPIAware()


def click(x, y, middle=False):
    hwnd = user.GetForegroundWindow()
    # Chrome's render-widget child starts at the viewport, below browser chrome.
    origins = []
    callback = ctypes.WINFUNCTYPE(wintypes.BOOL, wintypes.HWND, wintypes.LPARAM)

    @callback
    def visit(child, _):
        name = ctypes.create_unicode_buffer(128)
        user.GetClassNameW(child, name, len(name))
        if name.value == "Chrome_RenderWidgetHostHWND" and user.IsWindowVisible(child):
            point = wintypes.POINT()
            user.ClientToScreen(child, ctypes.byref(point))
            origins.append(point)
        return True

    user.EnumChildWindows(hwnd, visit, 0)
    assert origins, "Chrome viewport is not in the foreground window"
    origin = origins[0]
    assert user.SetCursorPos(round(origin.x + x), round(origin.y + y))
    user.mouse_event(0x20 if middle else 2, 0, 0, 0, 0)
    user.mouse_event(0x40 if middle else 4, 0, 0, 0, 0)


def link_positions(page):
    deadline = time.monotonic() + 60
    while time.monotonic() < deadline:
        image = Image.open(io.BytesIO(page.screenshot())).convert("RGB")
        # The production link style has a solid blue underline on each line.
        rows = {}
        for y in range(image.height):
            line = image.crop((0, y, image.width, y + 1))
            xs = [x for x, (r, g, b) in enumerate(line.getdata())
                  if abs(r - 90) < 4 and abs(g - 176) < 4 and b > 250]
            if len(xs) > 65:
                rows[y] = (min(xs) + 20, y - 3)
        starts = [p for y, p in rows.items() if y - 1 not in rows]
        if len(starts) == 2:
            return starts
        time.sleep(0.3)
    raise AssertionError("Two rendered hyperlink underlines did not appear")


def main(directory):
    handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=directory)
    with http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler) as server, sync_playwright() as pw:
        threading.Thread(target=server.serve_forever, daemon=True).start()
        browser = pw.chromium.launch(channel="chrome", headless=False,
                                     args=["--start-maximized", "--force-device-scale-factor=1"])
        context = browser.new_context(no_viewport=True)
        calendar = context.new_page()
        base = f"http://127.0.0.1:{server.server_port}/"
        calendar.goto(base)
        calendar.bring_to_front()
        positions = link_positions(calendar)
        for pos, name, middle in zip(positions, ["first", "second"], [True, False]):
            click(*pos)
            anchor = calendar.get_by_role("link", name="Открыть", include_hidden=True)
            anchor.wait_for(state="visible")
            expected = base + name + ".html"
            assert anchor.get_attribute("href") == expected
            box = anchor.bounding_box()
            with context.expect_page() as new_tab:
                click(box["x"] + box["width"] / 2, box["y"] + box["height"] / 2, middle)
            destination = new_tab.value
            destination.wait_for_url(expected)
            active, background = (calendar, destination) if middle else (destination, calendar)
            active.wait_for_function("document.visibilityState === 'visible' && document.hasFocus()")
            background.wait_for_function("document.visibilityState === 'hidden'")
            anchor.wait_for(state="detached")
            assert len(context.pages) == 2 and calendar.url == base
            print(f"{name}: one new tab at {destination.url}, active tab {active.url}", flush=True)
            destination.close()
        browser.close()


if __name__ == "__main__":
    main(Path(sys.argv[1]).resolve())
