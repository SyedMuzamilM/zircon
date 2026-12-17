# Zircon Web

A local, single-document text editor for browsers. It compiles Zircon's
`zircon_text` package to WebAssembly. The browser supplies the text field,
selection, copy/paste, file picker and downloads. The Zig document owns
edits, snapshots, undo/redo, UTF-16 ↔ byte offsets and literal search.

## Try it

1. With Zig 0.17.1 and Python 3 available, run `./tools/zig build web`
   in the repository root. This step does not need Cargo, npm or a web server.
2. Open **zig-out/web/zircon.html** in a browser that permits JavaScript and
   WebAssembly in local files. To use another device, copy just that HTML file.
   Some phone file previews do not run JavaScript.
3. Type or select **Open**. Use **Download** to export a new copy. This does
   not overwrite the original. Verify the download before closing. There is no
   autosave, crash recovery or sync. The edit indicator and discard prompt
   stay on after a download request because it can be canceled.

The file includes the script, CSS and WebAssembly. No application code fetches
external resources or uploads documents. A content security policy allows
only the packaged script by hash and the embedded WebAssembly module.

## Controls and limits

- Ctrl or Command + O, S, F: open, download, find. Enter or Shift+Enter in
  the search field: next or previous. Ctrl/Command + G or Shift + G (with
  Ctrl/Command held) repeats a search. Escape closes find.
- Ctrl/Command + Z or Shift + Z (with Ctrl/Command held): undo or redo.
  Up to 64 edits are retained. The history belongs to the open document.
- UTF-8 files up to 2 MiB. Uniform LF, CRLF or CR endings and an optional
  UTF-8 BOM survive export. Mixed endings, invalid UTF-8 and null bytes
  are rejected rather than silently converted. Columns count UTF-16 units.
- Literal search wraps and folds ASCII case by default. **Aa** enables exact
  case. There is no regex, native workspace, extension host, terminal or
  language server in this edition. It is not a native app for other platforms.

## Verification

`./tools/zig build check` includes compiling and packaging the web editor.
`./tools/zig build test-web` additionally uses Node.js (tested on Node 24)
to validate the delivered script hash and exercise the embedded module with
Unicode, invalid input, search boundaries, history and the size limit.

For a browser acceptance test, build `web` first. With Python Playwright and
the matching browser engines installed:

```sh
python3 tools/test_web_browser.py --engine chromium
python3 tools/test_web_browser.py --engine firefox
python3 tools/test_web_browser.py --engine webkit
```

These checks open the generated file at 1280 and 360 CSS pixels with HTTP(S)
blocked. They exercise the real controls, text input, search, history,
discard protection and byte-for-byte downloads. Narrow layout tests are
not a substitute for physical phones, mobile file pickers or soft keyboards.
