"""Check real pixels of the note painter against the same editor without SVG."""
import functools
import http.server
import io
import subprocess
import sys
import threading
import time
from contextlib import ExitStack

from PIL import Image, ImageChops
from playwright.sync_api import sync_playwright


def capture(page):
    page.evaluate("new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r)))")
    return Image.open(io.BytesIO(page.screenshot(scale="css"))).convert("RGB")


def caret_position(page):
    # Only the caret blinks while the document is stationary.
    box = (24, 24, 215, 50)
    initial = capture(page).crop(box)
    deadline = time.monotonic() + 4
    while time.monotonic() < deadline:
        diff = ImageChops.difference(initial, capture(page).crop(box)).getbbox()
        if diff and diff[3] - diff[1] >= 8:
            assert diff[2] - diff[0] <= 6, diff
            return box[0] + (diff[0] + diff[2]) / 2
    raise AssertionError("No blinking caret in the test line")


def measure(page, url):
    page.goto(url)
    page.wait_for_function("window.noteState && document.querySelector('flt-platform-view svg')")
    page.mouse.click(44, 34)
    keys = page.keyboard
    keys.press("Control+a")
    keys.press("Backspace")
    page.wait_for_function("noteState()[0].trim() === ''")
    prefix = "i" * 20
    keys.type(prefix, delay=35)
    page.wait_for_function("s => noteState()[0].trim() === s", arg=prefix)
    before = capture(page)
    keys.type("W" * 12)
    page.wait_for_function("noteState()[0].includes('WWWWWWWWWWWW')")
    after = capture(page)
    # This crop excludes both the original caret and the appended characters.
    box = (24, 24, 78, 50)
    shift = ImageChops.difference(before.crop(box), after.crop(box))
    assert not shift.getbbox(), f"Prefix changed at {shift.getbbox()}"
    keys.press("Home")
    for _ in prefix:
        keys.press("ArrowRight")
    page.wait_for_function("noteState()[1] === 20")
    caret = caret_position(page)
    keys.press("End")
    page.wait_for_function("noteState()[1] === 32")
    capture(page)
    page.mouse.click(caret, 34)
    capture(page)
    print("Blink center", caret, "clicked offset", page.evaluate("noteState()[1]"), flush=True)
    page.wait_for_function("noteState()[1] === 20")
    keys.type("!")
    page.wait_for_function("noteState()[0][20] === '!'")
    return after.crop((24, 24, 215, 50)), caret


def sustained(page):
    keys = page.keyboard
    keys.press("Backspace")
    keys.press("Home")
    keys.type("A")
    keys.press("Home")
    keys.press("Delete")
    keys.press("End")
    keys.press("Enter")
    for i in range(40):
        keys.insert_text("Привет, мир!   ")
        keys.type(f"Hello {i}.   ")
    page.wait_for_function("noteState()[0].includes('Hello 39.')")
    text = page.evaluate("noteState()[0]")
    assert text.count("Привет, мир!   ") == 40
    assert text.startswith("i" * 20 + "W" * 12 + "\n")
    # More than one visual line for the second logical paragraph.
    page.wait_for_function("Array.from(document.querySelectorAll('svg text')).some(t => t.getBBox().height > 40)")


def styled(page, url):
    page.goto(url)
    page.wait_for_function("window.noteState && document.querySelector('flt-platform-view svg')")
    page.mouse.click(50, 34)
    keys = page.keyboard
    keys.press("Control+Home")
    page.wait_for_function("noteState()[1] === 0")
    for word in ["Alpha", "Bravo", "Gamma", "Delta"]:
        page.evaluate("s => placeCaret(noteState()[0].indexOf(s) + 2)", word)
        capture(page)
        keys.type("x")
        page.wait_for_function("s => noteState()[0].includes(s)", arg=word[:2] + "x" + word[2:])
    page.evaluate("placeCaret(noteState()[0].indexOf('Existing'))")
    capture(page)
    keys.type("Additional text. ")
    page.wait_for_function("noteState()[0].includes('Additional text.')")
    return capture(page).crop((24, 24, 220, 92))


def main(directory):
    handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=directory)
    with ExitStack() as stack:
        server = stack.enter_context(http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler))
        threading.Thread(target=server.serve_forever, daemon=True).start()
        stack.callback(server.shutdown)
        pw = stack.enter_context(sync_playwright())
        base = f"http://127.0.0.1:{server.server_port}/"
        windows = sys.platform == "win32"
        cases = ([(1, 100), (1.25, 100), (1.5, 100)] if windows else
                 [(1, 100), (1, 90), (1, 110), (1, 125)])
        for scale, zoom in cases:
            browser = pw.chromium.launch(channel="chrome", headless=False,
                                         args=[f"--force-device-scale-factor={scale}"])
            page = browser.new_page(no_viewport=True)
            page.on("pageerror", lambda error: print(error, flush=True))
            page.goto(base)
            page.bring_to_front()
            page.wait_for_function("window.noteState && document.querySelector('flt-platform-view svg')")
            if zoom != 100:
                shortcut = "ctrl+minus" if zoom == 90 else "ctrl+equal"
                for step in ([110, 125] if zoom == 125 else [zoom]):
                    subprocess.run(["xdotool", "key", shortcut], check=True)
                    page.wait_for_function("d => Math.abs(devicePixelRatio - d) < 0.01", arg=step / 100)
            page.wait_for_function("d => Math.abs(devicePixelRatio - d) < 0.01",
                                   arg=scale * zoom / 100)
            native, expected = measure(page, base + "?reference")
            normal, caret = measure(page, base)
            print(f"scale={scale} zoom={zoom} caret={caret} reference={expected} "
                  f"pixel difference={ImageChops.difference(normal, native).getbbox()}", flush=True)
            assert caret == expected
            assert normal.tobytes() == native.tobytes(), "Glyph positions differ from Quill"
            sustained(page)
            if zoom == 100:
                plain = styled(page, base + "?styled&reference")
                painted = styled(page, base + "?styled")
                assert plain.tobytes() == painted.tobytes(), "Styled text shifted"
            browser.close()


if __name__ == "__main__":
    main(sys.argv[1])
