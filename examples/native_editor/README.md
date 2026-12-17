# Native Linux editor prototype

Open one existing text file or experiment in a scratch buffer. This example
uses Zircon's editor in a native Linux window, not the full workspace shell.
It does not create files, offer Save As, autosave or recover unsaved changes.

## Run

Use Zig 0.17.1, pkg-config and development packages for SDL2 (2.0.18+),
OpenGL ES 3 and FreeType. On Debian these include `libsdl2-dev`, `libgles-dev`
and `libfreetype-dev`. A working GLES 3 context is required.

```sh
./tools/zig build native-editor                       # scratch buffer
./tools/zig build native-editor -- path/to/file.zig   # existing UTF-8 file
```

Try Ctrl+A, typing, Ctrl+Z, Ctrl+Shift+Z, mouse selection, scrolling, clipboard
shortcuts, and resizing. The normal macOS application still uses AppKit,
CoreText and Metal. This example has no browser runtime.

- **Ctrl+S** saves only to the file opened at launch. The title indicates
  whether the buffer has unsaved changes. Scratch buffers cannot be saved:
  copy their contents before closing.
- **Ctrl+Q** or the window close button prompts when there are unsaved edits.
  Escape cancels, Ctrl+S saves a named file and exits on success, and
  Ctrl+Shift+Q explicitly discards edits at the prompt.
- If an external change blocks a save, the editor stays open. Copy the local
  edits elsewhere before reopening the file. Save reuses the workspace's
  64 MiB limit, metadata and digest checks, and atomic replacement. These
  are optimistic checks, not file locks: a concurrent writer can still race
  the last check and rename.

## Architecture and limits

- SDL supplies window events, clipboard access and the graphics context, not
  widgets. The portable app runtime owns the view, input dispatch, layout and
  the committed `ui.graphics.Scene`. Editing uses `zircon_editor.Editor` and
  `zircon_text.Document`.
- The Zig renderer turns ordered rectangles, text and line segments into an
  instanced GLES draw with per-instance clipping. It caches FreeType coverage
  masks for the bundled [Lilex](../../packages/zircon_ui/src/text/fonts/Lilex-OFL.txt)
  font in a bounded atlas. Image, gradient and transformed primitives are not
  implemented. The example uses the portable eight-pixel fixed advance at 14 px,
  not native shaping, high-DPI scaling, composition or font fallback.
- The Linux commands are opt-in; the portable checks and macOS build do not
  need SDL, GLES or FreeType.

## Verification

```sh
SDL_VIDEODRIVER=offscreen LIBGL_ALWAYS_SOFTWARE=1 ./tools/zig build test-native-editor
```

The test drives the same native adapter with SDL input events and reads the
actual GLES framebuffer. It checks syntax and caret pixels, the selection,
replacement text and undo. The printed frame hashes are diagnostic, not golden
values. A separate temporary-file test exercises save, cancel, refusal to
overwrite external edits, and explicit discard. With an SDL build lacking
the offscreen driver, use a running display.

Tested on Linux x86-64 with Mesa llvmpipe (software, OpenGL ES 3.2), both
offscreen and through a visible X11 window on Xvfb. X11 input testing included
select-all, typing, resizing, undo and clean Ctrl+Q exit. A second X11 run
opened a test file, saved with mode 0640 preserved, canceled a close prompt,
and confirmed that a same-size external edit blocked both save and save-on-exit.
No hardware GPU, Wayland, Windows or mobile runtime has been verified here.
