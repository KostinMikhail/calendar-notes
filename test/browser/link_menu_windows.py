"""Exercise the shared hyperlink menu with Win32 mouse input and headed Chrome."""
import ctypes
from ctypes import wintypes
import functools
import http.server
import json
from pathlib import Path
import sys
import threading
import time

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


def main(directory):
    handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=directory)
    with http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler) as server, sync_playwright() as pw:
        threading.Thread(target=server.serve_forever, daemon=True).start()
        browser = pw.chromium.launch(channel="chrome", headless=False,
                                     args=["--start-maximized", "--force-device-scale-factor=1"])
        context = browser.new_context(no_viewport=True)
        calendar = context.new_page()
        base = f"http://127.0.0.1:{server.server_port}/"
        calendar.on("pageerror", lambda error: print(error, flush=True))
        calendar.on("console", lambda msg: print(msg.text, flush=True) if msg.text.startswith("input:") else None)
        calendar.add_init_script("""for (const type of ['pointerdown', 'click', 'auxclick']) {
            addEventListener(type, e => console.log('input:', type, e.button,
                e.clientX, e.clientY, e.composedPath().slice(0, 3).map(el => el.localName).join('/')), true);
        }""")
        calendar.goto(base)
        calendar.bring_to_front()
        calendar.wait_for_function("window.linkHitPoints && linkHitPoints().Draft")
        click(*calendar.evaluate("linkHitPoints().Draft"))
        calendar.keyboard.press("End")
        calendar.keyboard.type(" still here")
        calendar.wait_for_function("linkDocument().includes('Draft still here')")
        original = calendar.evaluate("linkDocument()")
        def click_label(label):
            point = calendar.evaluate("label => linkHitPoints()[label]", label)
            assert point, label
            print(f"Click {label!a} at {point}", flush=True)
            click(*point)

        chrome_window = user.GetForegroundWindow()
        for name, middle in [("first", False), ("second", True), ("first", True), ("second", False)]:
            click_label(f"Open the {name} destination")
            anchor = calendar.get_by_role("link", name="Открыть", include_hidden=True)
            anchor.wait_for(state="visible")
            expected = base + name + ".html"
            assert anchor.get_attribute("href") == expected
            calendar.wait_for_function("linkHitPoints()['Открыть']")
            target = calendar.evaluate("linkHitPoints()['Открыть']")
            with context.expect_page() as new_tab:
                click(*target, middle=middle)
            destination = new_tab.value
            destination.wait_for_url(expected)
            # Inspect the title of the actual foreground Chrome window.
            # Playwright can emulate page focus for attached debugging targets.
            active = calendar if middle else destination
            title = active.title()
            assert title
            deadline = time.monotonic() + 10
            while True:
                caption = ctypes.create_unicode_buffer(512)
                user.GetWindowTextW(user.GetForegroundWindow(), caption, len(caption))
                if user.GetForegroundWindow() == chrome_window and caption.value.startswith(title):
                    break
                assert time.monotonic() < deadline, (caption.value, title)
                time.sleep(0.05)
            anchor.wait_for(state="detached")
            assert len(context.pages) == 2 and calendar.url == base
            print(f"{name}: one new tab at {destination.url}, foreground: {caption.value}", flush=True)
            destination.close()
            calendar.bring_to_front()
            calendar.evaluate("new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r)))")
            calendar.wait_for_function("!linkHitPoints()['Открыть']")
            assert calendar.evaluate("linkDocument()") == original

        # Copy keeps the popup open, editing changes its target, unlink retains text.
        click_label("Open the first destination")
        anchor.wait_for(state="visible")
        context.grant_permissions(["clipboard-read", "clipboard-write"], origin=base.rstrip("/"))
        click(*calendar.evaluate("url => linkHitPoints()[url]", base + "first.html"))
        calendar.wait_for_function("async url => await navigator.clipboard.readText() === url",
                                   arg=base + "first.html")
        click(*calendar.evaluate("linkHitPoints()['Изменить']"))
        field = calendar.locator("input:focus, textarea:focus")
        field.fill(base + "edited.html")
        field.press("Enter")
        calendar.wait_for_function("linkDocument().includes('edited.html')")
        click_label("Open the first destination")
        anchor.wait_for(state="visible")
        assert anchor.get_attribute("href") == base + "edited.html"
        click(*calendar.evaluate("linkHitPoints()['Убрать ссылку']"))
        calendar.wait_for_function("!linkDocument().includes('edited.html')")
        document = json.loads(calendar.evaluate("linkDocument()"))
        assert "".join(op["insert"] for op in document) == "".join(
            op["insert"] for op in json.loads(original))
        assert any(op.get("attributes", {}).get("link") == base + "second.html" for op in document)
        browser.close()


if __name__ == "__main__":
    main(Path(sys.argv[1]).resolve())
