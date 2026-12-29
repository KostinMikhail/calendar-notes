"""Exercise the shared hyperlink menu with Win32 mouse input and headed Chrome."""
from contextlib import ExitStack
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


def click(page, x, y, middle=False, drift=0):
    # The renderer HWND can outlive a closed tab. Calibrate screen coordinates
    # against a real mousemove in the current viewport at device scale 1.
    hwnd = user.GetForegroundWindow()
    rect = wintypes.RECT()
    assert user.GetClientRect(hwnd, ctypes.byref(rect))
    center = wintypes.POINT(rect.right // 2, rect.bottom // 2)
    assert user.ClientToScreen(hwnd, ctypes.byref(center))
    page.evaluate("""() => {
        window.mouseOrigin = null;
        addEventListener('mousemove', e => {
            window.mouseOrigin = [e.screenX - e.clientX, e.screenY - e.clientY];
        }, {once: true, capture: true});
    }""")
    assert user.SetCursorPos(center.x + 1, center.y)
    assert user.SetCursorPos(center.x, center.y)
    origin = page.wait_for_function("window.mouseOrigin").json_value()
    assert user.SetCursorPos(round(origin[0] + x), round(origin[1] + y))
    user.mouse_event(0x20 if middle else 2, 0, 0, 0, 0)
    if drift:
        # A small movement inside the same menu row must not drag its URL.
        assert user.SetCursorPos(round(origin[0] + x + drift), round(origin[1] + y))
        time.sleep(0.1)
    user.mouse_event(0x40 if middle else 4, 0, 0, 0, 0)


def check_clipboard(page, context, base):
    page.wait_for_function("!linkHitPoints()['Открыть']")
    page.evaluate("selectDestination(false)")
    page.wait_for_function("linkHitPoints().Root && linkDocument()?.includes('Child')")
    print("Source:", page.evaluate("linkDocument()"), flush=True)
    page.evaluate("""() => addEventListener('paste', e => console.log('input:',
        e.clipboardData.types.join(','), e.clipboardData.getData('text/plain')), true)""")
    click(page, *page.evaluate("linkHitPoints().Root"))
    press = page.keyboard.press
    press("Control+a")
    page.wait_for_function("window.calendarCopySelection?.()?.[0].endsWith('Child')")
    press("Control+c")
    page.wait_for_function("async () => (await navigator.clipboard.readText()).includes('Child')")
    print("Copied:", page.evaluate("navigator.clipboard.readText()"), flush=True)
    press("Control+End")
    page.wait_for_function("linkDocument() && noteCaret === 'Root\\nOpen the first destination\\nChild'.length")
    press("Control+v")
    page.wait_for_function("linkDocument().split('Root').length === 3")
    same = json.loads(page.evaluate("linkDocument()"))
    print("Same note:", same, flush=True)
    page.evaluate("selectDestination(true)")
    page.wait_for_function("linkHitPoints().Target")
    click(page, *page.evaluate("linkHitPoints().Target"))
    page.wait_for_function("linkDocument()?.includes('Target') && noteCaret >= 0")
    press("Control+End")
    page.wait_for_function("linkDocument() && noteCaret === 6")
    press("Control+v")
    page.wait_for_function("linkDocument().includes('Child')")
    # Keep typing across the five-second autosave interval immediately after paste.
    suffix = " typing 123" * 6
    page.keyboard.type(suffix, delay=90)
    page.wait_for_function("s => linkDocument().includes('Child' + s)", arg=suffix)
    pasted = json.loads(page.evaluate("linkDocument()"))
    print("Other note:", pasted, flush=True)
    for ops, count in [(same, 2), (pasted, 1)]:
        levels = [op["attributes"].get("indent", 0) for op in ops
                  if op.get("attributes", {}).get("list") == "ordered"]
        assert levels == [0, 1, 2] * count, levels
        links = [op for op in ops if op.get("attributes", {}).get("link")]
        assert len(links) == count
        for op in links:
            assert op["insert"] == "Open the first destination"
            assert op["attributes"]["bold"] and op["attributes"]["link"] == base + "first.html"
    assert "".join(op["insert"] for op in pasted) == "Target\nRoot\nOpen the first destination\nChild" + suffix + "\n"
    page.evaluate("selectDestination(false)")
    page.wait_for_function("linkDocument()?.split('Root').length === 3")
    page.evaluate("selectDestination(true)")
    page.wait_for_function("linkHitPoints().Target && linkDocument().includes('Child')")
    assert json.loads(page.evaluate("linkDocument()")) == pasted
    click(page, *page.evaluate("linkHitPoints()['Open the first destination']"))
    with context.expect_page() as opened:
        page.get_by_role("link", name="Открыть", include_hidden=True).click()
    opened.value.wait_for_url(base + "first.html")
    opened.value.close()
    page.bring_to_front()
    page.wait_for_function("!linkHitPoints()['Открыть']")
    click(page, *page.evaluate("linkHitPoints().Target"))
    press("Control+Home")
    page.wait_for_function("linkDocument() && noteCaret === 0")
    press("Shift+End")
    page.wait_for_function("linkDocument() && noteCaret === 6")
    page.evaluate("navigator.clipboard.writeText('Plain')")
    press("Control+v")
    page.wait_for_function("linkDocument().includes('Plain')")
    plain = json.loads(page.evaluate("linkDocument()"))
    print("Plain paste:", plain, flush=True)
    assert plain == [{"insert": "Plain\nRoot"}, *pasted[1:]], plain
    page.evaluate("""async () => {
        const canvas = document.createElement('canvas');
        canvas.width = canvas.height = 16;
        const png = await new Promise(resolve => canvas.toBlob(resolve, 'image/png'));
        await navigator.clipboard.write([new ClipboardItem({'image/png': png})]);
    }""")
    press("Control+v")
    page.wait_for_function("""() => {
        const status = Object.keys(linkHitPoints()).filter(s => s.includes('артинк')).join();
        if (status && status !== window.previousStatus) console.log('input:', status);
        window.previousStatus = status;
        return linkDocument().includes('img:');
    }""", timeout=45000)
    assert page.evaluate("linkDocument().includes('Plain')")


def main(directory):
    handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=directory)
    with http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler) as server, ExitStack() as cleanup, sync_playwright() as pw:
        # Drain request threads before Python finalizes stderr on Windows.
        server.daemon_threads = False
        worker = threading.Thread(target=server.serve_forever)
        worker.start()
        cleanup.callback(worker.join)
        cleanup.callback(server.shutdown)
        browser = pw.chromium.launch(channel="chrome", headless=False,
                                     ignore_default_args=["--disable-popup-blocking"],
                                     args=["--start-maximized", "--force-device-scale-factor=1"])
        context = browser.new_context(no_viewport=True)
        calendar = context.new_page()
        base = f"http://127.0.0.1:{server.server_port}/"
        calendar.on("pageerror", lambda error: print(error, flush=True))
        calendar.on("console", lambda msg: print(msg.text, flush=True) if msg.type == "error" or msg.text.startswith("input:") else None)
        calendar.add_init_script("""for (const type of ['pointerdown', 'click', 'auxclick']) {
            addEventListener(type, e => console.log('input:', type, e.button,
                e.clientX, e.clientY, e.composedPath().slice(0, 3).map(el => el.localName).join('/')), true);
        }""")
        calendar.goto(base)
        calendar.bring_to_front()
        calendar.wait_for_function("window.linkHitPoints && linkHitPoints().Draft")
        click(calendar, *calendar.evaluate("linkHitPoints().Draft"))
        calendar.keyboard.press("End")
        calendar.keyboard.type(" still here")
        calendar.wait_for_function("linkDocument().includes('Draft still here')")
        original = calendar.evaluate("linkDocument()")
        def click_label(label):
            # A closing popup can still own hit testing for a frame after
            # its HTML has detached. Wait for the note span to be interactive.
            calendar.wait_for_function("""label => {
                const p = linkHitPoints()[label];
                return p && hitLinkText(...p)?.includes(label);
            }""", arg=label)
            point = calendar.evaluate("label => linkHitPoints()[label]", label)
            assert point, label
            print(f"Click {label!a} at {point}", flush=True)
            click(calendar, *point)

        chrome_window = user.GetForegroundWindow()
        for name, middle in [("first", False), ("second", True), ("first", True), ("second", False)]:
            click_label(f"Open the {name} destination")
            anchor = calendar.get_by_role("link", name="Открыть", include_hidden=True)
            anchor.wait_for(state="visible")
            expected = base + name + ".html"
            assert anchor.get_attribute("href") == expected
            calendar.wait_for_function("linkHitPoints()['Открыть']")
            target = calendar.evaluate("linkHitPoints()['Открыть']")
            # Reproduce the real overlap. A short note can pass even when
            # the editor intercepts every click inside its textarea.
            assert anchor.evaluate("""(a, [x, y]) => {
                const field = document.querySelector('flt-text-editing-host textarea');
                const r = field?.getBoundingClientRect();
                return r && x >= r.left && x < r.right && y >= r.top && y < r.bottom
                    && document.elementFromPoint(x, y) === a;
            }""", target), "The overlapping editor must yield the Open row to its anchor"
            with context.expect_page() as new_tab:
                click(calendar, *target, middle=middle, drift=6 if name == "second" and not middle else 0)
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
        click(calendar, *calendar.evaluate("url => linkHitPoints()[url]", base + "first.html"))
        calendar.wait_for_function("async url => await navigator.clipboard.readText() === url",
                                   arg=base + "first.html")
        click(calendar, *calendar.evaluate("linkHitPoints()['Изменить']"))
        field = calendar.locator("input:focus, textarea:focus")
        field.fill(base + "edited.html")
        field.press("Enter")
        calendar.wait_for_function("linkDocument().includes('edited.html')")
        click_label("Open the first destination")
        anchor.wait_for(state="visible")
        assert anchor.get_attribute("href") == base + "edited.html"
        click(calendar, *calendar.evaluate("linkHitPoints()['Убрать ссылку']"))
        calendar.wait_for_function("!linkDocument().includes('edited.html')")
        document = json.loads(calendar.evaluate("linkDocument()"))
        assert "".join(op["insert"] for op in document) == "".join(
            op["insert"] for op in json.loads(original))
        assert any(op.get("attributes", {}).get("link") == base + "second.html" for op in document)
        check_clipboard(calendar, context, base)
        browser.close()


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8")
    main(Path(sys.argv[1]).resolve())
