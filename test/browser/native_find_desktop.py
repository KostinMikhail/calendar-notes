"""Run under X11 with desktop Chrome, xdotool, Pillow and Tesseract installed."""
import contextlib
import functools
import http.server
import io
import json
import os
import re
import subprocess
import sys
import tempfile
import threading
import time
import urllib.request

from PIL import ImageGrab, ImageOps
import websocket

def keys(*args):
    subprocess.run(["xdotool", *args], check=True)

def screen():
    return ImageGrab.grab().convert("RGB")

def until(check, description, timeout=30):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        result = check()
        if result:
            return result
        time.sleep(0.2)
    raise AssertionError(description)

def ocr(image):
    output = io.BytesIO()
    ImageOps.grayscale(image).resize((image.width * 3, image.height * 3)).save(output, "PNG")
    return subprocess.run(["tesseract", "stdin", "stdout", "--psm", "11"],
                          input=output.getvalue(), capture_output=True, check=True).stdout.decode()

def count_is(expected):
    image = screen()
    crop = image.crop((image.width // 2, 30, image.width, 210))
    value = ocr(crop)
    return re.search(r"(?<!\d)" + expected + r"(?!\d)", re.sub(r"\s+", "", value))

def highlight():
    # Active Find result in the note, outside Chrome's toolbar and Find bar.
    area = screen().crop((0, 90, 480, 260))
    colors = area.copy()
    colors.putdata([
        (255, 255, 255) if r >= 230 and 70 < g < 220 and b < 100 else (0, 0, 0)
        for r, g, b in area.getdata()
    ])
    if colors.convert("L").histogram()[255] > 100:
        x, y, _, bottom = colors.getbbox()
        return x + 2, 90 + (y + bottom) // 2
    return None

def find(phrase, match):
    keys("key", "ctrl+f")
    keys("key", "ctrl+a")
    keys("type", "--clearmodifiers", phrase)
    until(lambda: count_is("1/1" if match else "0/0"),
          f"Native Find bar showed an unexpected count for {phrase!r}")
    if match:
        where = until(highlight, "No visible highlight on the note")
    else:
        until(lambda: not highlight(), "Highlight survived an absent query")
        where = None
    keys("key", "Escape")
    return where

def check_trailing_spaces(tab):
    # Blink reports the bounds of the glyphs actually laid out in the SVG,
    # including any scale applied by textLength. Ignore whitespace and caret.
    def bounds(expected, prefix):
        measure = """(expected, prefix) => {
            function* paragraphs(root) {
                yield* root.querySelectorAll('svg text');
                for (const el of root.querySelectorAll('*')) {
                    if (el.shadowRoot) yield* paragraphs(el.shadowRoot);
                }
            }
            const lines = Array.from(paragraphs(document));
            if (!expected) return lines.map(line => line.textContent);
            const line = lines.find(node => node.textContent === expected);
            if (!line) return null;
            const walker = document.createTreeWalker(line, NodeFilter.SHOW_TEXT);
            const range = document.createRange();
            let node = walker.nextNode(), remaining = prefix.length;
            range.setStart(node, 0);
            while (node && remaining > node.length) {
                remaining -= node.length;
                node = walker.nextNode();
            }
            if (!node) return null;
            range.setEnd(node, remaining);
            const rect = range.getBoundingClientRect();
            return [rect.width, rect.height];
        }"""
        expression = f"({measure})({json.dumps(expected)}, {json.dumps(prefix)})"
        tab.send(json.dumps({"id": 1, "method": "Runtime.evaluate",
                             "params": {"expression": expression, "returnByValue": True}}))
        result = json.loads(tab.recv())["result"]
        assert "exceptionDetails" not in result, result
        return result["result"].get("value")

    for phrase in ("W", "Several glyphs"):
        before = until(lambda: bounds(phrase, phrase),
                       f"Missing fixture line {phrase!r}: {bounds('', '')}")
        x, y = find(phrase, True)
        keys("mousemove", str(x), str(y), "click", "1", "key", "End")
        keys("key", "--repeat", "64", "--delay", "12", "space")
        padded = phrase + " " * 64
        for suffix in ("", "X"):
            if suffix:
                keys("type", suffix)
            after = until(lambda: bounds(padded + suffix, phrase),
                          "The editor did not preserve the typed text and spaces")
            assert max(abs(a - b) for a, b in zip(before, after)) <= 1, (
                f"{phrase!r}: glyph dimensions changed from {before} to {after}"
            )
            print(f"{phrase!r} followed by 64 spaces and {suffix!r}: {before} -> {after}")

def main(directory):
    handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=directory)
    with http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler) as server, tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as profile:
        threading.Thread(target=server.serve_forever, daemon=True).start()
        args = [os.environ.get("CHROME_BIN", "google-chrome"), "--no-first-run",
                "--no-default-browser-check", "--disable-search-engine-choice-screen",
                "--disable-gpu", "--disable-dev-shm-usage", "--lang=en-US",
                "--window-position=0,0", "--window-size=1280,800", f"--user-data-dir={profile}", "--remote-debugging-port=0",
                f"http://127.0.0.1:{server.server_port}/"]
        proc = subprocess.Popen(args)
        try:
            wid = subprocess.check_output(
                ["timeout", "30", "xdotool", "search", "--sync", "--onlyvisible", "--name", "calendar_notes"],
                text=True).splitlines()[-1]
            keys("windowfocus", "--sync", wid)
            until(lambda: "calendar native phrase" in ocr(screen().crop((0, 80, 480, 260))).lower(),
                  "The formatted note did not appear in Chrome", timeout=60)
            x, y = find("Calendar native phrase", True)
            find("absent phrase zzz", False)
            keys("mousemove", str(x), str(y), "click", "1", "key", "End")
            keys("type", "--clearmodifiers", " revised")
            find("phrase revised", True)
            find("absent phrase zzz", False)
            with open(os.path.join(profile, "DevToolsActivePort")) as active_port:
                port = active_port.readline().strip()
            with urllib.request.urlopen(f"http://127.0.0.1:{port}/json/list") as response:
                target = next(t for t in json.load(response) if t["type"] == "page"
                              and t["url"] == args[-1])
            with contextlib.closing(websocket.create_connection(
                    target["webSocketDebuggerUrl"], suppress_origin=True)) as tab:
                check_trailing_spaces(tab)
            print("Native Ctrl+F: reading and editing both 1/1 with highlight, absent 0/0.")
        except Exception:
            screen().save("/tmp/native-find-failure.png")
            raise
        finally:
            proc.terminate()
            proc.wait(timeout=15)

if __name__ == "__main__":
    main(sys.argv[1])
