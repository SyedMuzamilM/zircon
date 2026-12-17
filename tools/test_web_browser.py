"""Optional offline browser acceptance test. Requires Python Playwright."""

import argparse
from pathlib import Path

from playwright.sync_api import expect, sync_playwright


def exercise(browser, uri, width):
    # WebKit blocks even file:// in its simulated offline mode. Block HTTP(S)
    # requests explicitly so we can still load the packaged file on all engines.
    page = browser.new_page(viewport={"width": width, "height": 740})
    for scheme in ("http", "https"):
        page.route(scheme + "://**/*", lambda route: route.abort())
    errors = []
    page.on("pageerror", lambda error: errors.append(str(error)))
    page.on("request", lambda req: errors.append(req.url) if req.url.startswith("http") else None)
    page.set_default_timeout(7000)
    page.goto(uri)
    edit = page.locator("#editor")
    expect(edit).to_be_enabled()
    edit.click()
    page.keyboard.type("one")
    page.keyboard.press("Enter")
    page.keyboard.type("two")
    expect(page.locator("#position")).to_have_text("Ln 2, Col 4")
    assert edit.input_value() == "one\ntwo"
    edit.fill("hello 😀 hello")
    edit.fill("hello 😄 hello")
    page.click("#undo")
    assert edit.input_value() == "hello 😀 hello"
    page.click("#redo")
    assert edit.input_value() == "hello 😄 hello"
    page.keyboard.press("Control+z")
    assert edit.input_value() == "hello 😀 hello"
    page.keyboard.press("Control+Shift+z")
    assert edit.input_value() == "hello 😄 hello"

    page.click("#find")
    assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")
    page.fill("#query", "hello")
    edit.evaluate("e => e.setSelectionRange(0, 0)")
    page.click("#prev")
    assert edit.evaluate("e => [e.selectionStart, e.selectionEnd]") == [9, 14]
    page.click("#next")
    assert edit.evaluate("e => [e.selectionStart, e.selectionEnd]") == [0, 5]
    page.fill("#query", "no match")
    page.click("#next")
    assert page.inner_text("#notice") == "No match"
    page.click("#close")
    page.click("#wrap")
    assert edit.get_attribute("wrap") == "off"
    page.once("dialog", lambda dialog: dialog.dismiss())
    page.click("#new")
    assert edit.input_value() == "hello 😄 hello"

    def upload(data):
        page.set_input_files("#file", {"name": "demo.txt", "mimeType": "text/plain", "buffer": data})

    page.once("dialog", lambda dialog: dialog.accept())
    page.click("#new")
    if width == 1280:
        # Defer the first read so it cannot overwrite a newer file.
        page.evaluate("""() => {
            const read = File.prototype.arrayBuffer;
            File.prototype.arrayBuffer = function () {
                File.prototype.arrayBuffer = read;
                return new Promise(resolve => { window.finishRead = () => resolve(read.call(this)); });
            };
        }""")
        page.set_input_files("#file", {"name": "late.txt", "mimeType": "text/plain", "buffer": b"late"})
    source = "\ufeffhello\r\n雪🚀\r\n"
    upload(source.encode())
    expect(page.locator("#name")).to_have_text("demo.txt")
    if width == 1280:
        page.evaluate("async () => { window.finishRead(); await new Promise(requestAnimationFrame); }")
        expect(page.locator("#name")).to_have_text("demo.txt")
    assert edit.input_value() == "hello\n雪🚀\n"
    assert page.is_disabled("#undo")
    for data, expected in [(b"\xff", "UTF-8"), (b"a\nb\r\n", "Mixed"), (b"a\0b", "null bytes")]:
        page.evaluate("document.querySelector('#notice').textContent = ''")
        upload(data)
        expect(page.locator("#notice")).to_contain_text(expected)
        assert edit.input_value() == "hello\n雪🚀\n"
    edit.fill("hello!\n雪🚀\n")
    with page.expect_download() as event:
        page.click("#download")
    result = event.value
    assert result.suggested_filename == "demo.txt"
    assert result.path().read_bytes() == source.replace("hello", "hello!").encode()
    if width == 1280:
        # The physical file is full even though LF normalization and the BOM
        # make the in-memory document smaller. An edit must stay re-openable.
        maximum = 2 * 1024 * 1024
        source = b"\xef\xbb\xbf" + (b"x" * 126 + b"\r\n") * (maximum // 128 - 1) + b"x" * 125
        assert len(source) == maximum
        page.once("dialog", lambda dialog: dialog.accept())
        upload(source)
        expect(page.locator("#undo")).to_be_disabled(timeout=15000)
        edit.evaluate("""e => {
            e.setRangeText('a', 0, 0);
            e.dispatchEvent(new Event('input'));
        }""")
        expect(page.locator("#notice")).to_contain_text("Edit not applied")
        assert page.is_disabled("#undo")
    assert not errors, errors
    page.close()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("file", type=Path, nargs="?", default=Path("zig-out/web/zircon.html"))
    parser.add_argument("--engine", choices=["chromium", "firefox", "webkit"], default="chromium")
    parser.add_argument("--executable")
    args = parser.parse_args()
    with sync_playwright() as api:
        browser = getattr(api, args.engine).launch(executable_path=args.executable)
        for width in (1280, 360):
            exercise(browser, args.file.resolve().as_uri(), width)
            print(args.engine, browser.version, width, "px passed")
        browser.close()


if __name__ == "__main__":
    main()
