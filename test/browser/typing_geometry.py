"""Compare actual desktop Chrome pixels with Quill's own paragraph painter."""
import functools
import http.server
import io
import sys
import threading
from contextlib import ExitStack

from PIL import Image, ImageChops
from playwright.sync_api import sync_playwright


def capture(page):
    page.evaluate("new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r)))")
    return Image.open(io.BytesIO(page.screenshot())).convert("RGB")


def measure(page, url):
    page.goto(url)
    page.wait_for_function("window.noteState && document.querySelector('flutter-view')")
    page.wait_for_function("document.querySelector('flt-platform-view svg')")
    page.mouse.click(44, 34)
    keys = page.keyboard
    keys.press("Control+a")
    keys.press("Backspace")
    page.wait_for_function("noteState()[0].trim() === ''")
    prefix = "iiiiiiiiiiiiiiiiiiii"
    keys.type(prefix, delay=35)
    page.wait_for_function("s => noteState()[0].trim() === s", arg=prefix)
    before = capture(page)
    keys.type("WWWWWWWWWWWW")
    page.wait_for_function("noteState()[0].includes('WWWWWWWWWWWW')")
    after = capture(page)
    # Leftmost part of the line excludes both the caret and new characters.
    box = (24, 24, 78, 50)
    shift = ImageChops.difference(before.crop(box), after.crop(box))
    print("Changed prefix pixels:", sum(bool(v) for v in shift.convert("L").getdata()), flush=True)
    keys.press("Home")
    for _ in range(len(prefix)):
        keys.press("ArrowRight")
    page.wait_for_function("noteState()[1] === 20")
    keys.type("!")
    page.wait_for_function("noteState()[0][20] === '!'")
    dark = after.convert("L")
    columns = [x for x in range(24, 220) if min(dark.crop((x, 24, x+1, 50)).getdata()) < 170]
    print("Ink columns:", columns, flush=True)
    return after.crop((24, 24, 215, 50)), shift


def main(directory):
    handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=directory)
    with ExitStack() as stack:
        server = stack.enter_context(http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler))
        threading.Thread(target=server.serve_forever, daemon=True).start()
        stack.callback(server.shutdown)
        pw = stack.enter_context(sync_playwright())
        browser = pw.chromium.launch(channel="chrome", headless=False)
        page = browser.new_page(viewport={"width": 900, "height": 600})
        page.on("pageerror", lambda error: print(error, flush=True))
        base = f"http://127.0.0.1:{server.server_port}/"
        normal, shift = measure(page, base)
        native, _ = measure(page, base + "?reference")
        print("Different pixels from native Quill:", ImageChops.difference(
            normal, native).convert("L").getbbox(), flush=True)
        assert not shift.getbbox(), "The typed prefix moved"
        assert normal.tobytes() == native.tobytes(), "Glyph positions differ from Quill"
        browser.close()


if __name__ == "__main__":
    main(sys.argv[1])
