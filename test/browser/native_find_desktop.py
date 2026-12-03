"""Run under X11 with desktop Chrome, xdotool, Pillow and Tesseract installed."""
import functools
import http.server
import io
import os
import re
import subprocess
import sys
import tempfile
import threading
import time

from PIL import ImageGrab, ImageOps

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

def check_trailing_spaces(x, y):
    # Measure the actual painted letters, excluding the caret at Home.
    left = x - 2
    def ink():
        area = screen().crop((left + 2, y - 12, left + 900, y + 14))
        mask = ImageOps.grayscale(area).point(lambda v: 255 if v < 100 else 0)
        return mask.getbbox()

    for phrase in ("W", "Several words"):
        keys("mousemove", str(x), str(y), "click", "1", "key", "ctrl+a")
        keys("type", "--clearmodifiers", phrase)
        keys("key", "Home")
        until(lambda: ink() is not None, "No note text to measure")
        time.sleep(0.3)
        before = ink()
        keys("key", "End")
        keys("key", "--repeat", "64", "--delay", "12", "space")
        keys("type", "X")
        until(lambda: ink() and ink()[2] > before[2] + 100,
              "Trailing spaces did not move the following letter")
        keys("key", "BackSpace", "Home")
        time.sleep(0.4)
        after = ink()
        assert after and max(abs(a - b) for a, b in zip(before, after)) <= 2, (
            f"{phrase!r}: ink bounds changed from {before} to {after} after 64 spaces"
        )
        print(f"{phrase!r}: ink bounds {before} -> {after} after 64 spaces")

def main(directory):
    handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=directory)
    with http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler) as server, tempfile.TemporaryDirectory() as profile:
        threading.Thread(target=server.serve_forever, daemon=True).start()
        args = [os.environ.get("CHROME_BIN", "google-chrome"), "--no-first-run",
                "--no-default-browser-check", "--disable-search-engine-choice-screen",
                "--disable-gpu", "--disable-dev-shm-usage", "--lang=en-US",
                "--window-position=0,0", "--window-size=1280,800", f"--user-data-dir={profile}",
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
            check_trailing_spaces(x, y)
            print("Native Ctrl+F: reading and editing both 1/1 with highlight, absent 0/0.")
        except Exception:
            screen().save("/tmp/native-find-failure.png")
            raise
        finally:
            proc.terminate()
            proc.wait(timeout=15)

if __name__ == "__main__":
    main(sys.argv[1])
