# Native Linux editor prototype

This example puts the existing Zircon editor in a native Linux window. It is
an editable scratch buffer, **not a file editor yet**. Copy your changes before
closing. There is no disk persistence, recovery or workspace shell here.

## Run

Use Zig 0.17.1, pkg-config and development packages for SDL2 (2.0.18+),
OpenGL ES 3 and FreeType. On Debian these include `libsdl2-dev`, `libgles-dev`
and `libfreetype-dev`. A working GLES 3 context is required.

```sh
./tools/zig build native-editor
```

Try Ctrl+A, typing, Ctrl+Z, Ctrl+Shift+Z, mouse selection, scrolling, clipboard
shortcuts, and resizing. Ctrl+Q closes the example. Linux key combinations
are mapped to Zircon semantic commands. The normal macOS application still
uses AppKit, CoreText and Metal. This example has no browser runtime.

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
values. With an SDL build lacking the offscreen driver, use a running display.

Tested on Linux x86-64 with Mesa llvmpipe (software, OpenGL ES 3.2), both
offscreen and through a visible X11 window on Xvfb. X11 input testing included
select-all, typing, resize from 832×480 to 600×320, undo and clean Ctrl+Q exit.
No hardware GPU, Wayland, Windows or mobile runtime has been verified here.
