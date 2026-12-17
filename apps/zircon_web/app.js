"use strict";

const $ = id => document.getElementById(id);
const editor = $("editor");
const query = $("query");
const bytes = new TextEncoder();
// Keep U+FEFF if it is part of the document rather than a file header.
const decoder = new TextDecoder("utf-8", { fatal: true, ignoreBOM: true });
const binary = "{{WASM}}";

function notice(text = "", problem = false) {
  $("notice").textContent = text;
  $("notice").classList.toggle("error", problem);
}

function toggle(button) {
  const next = button.getAttribute("aria-pressed") !== "true";
  button.setAttribute("aria-pressed", String(next));
  return next;
}

// Find a single contiguous replacement in UTF-16. Two different emoji can
// share a high or low surrogate, so move either split edge out by one unit.
function difference(before, after) {
  let start = 0, end = before.length, inserted = after.length;
  while (start < end && start < inserted && before[start] === after[start]) start++;
  const low = n => n >= 0xdc00 && n <= 0xdfff;
  if (start && low(before.charCodeAt(start))) start--;
  while (end > start && inserted > start && before[end - 1] === after[inserted - 1]) {
    end--;
    inserted--;
  }
  if (low(before.charCodeAt(end))) {
    end++;
    inserted++;
  }
  return { start, end, inserted };
}

function connect(core) {
  let text = "", clean, filename, eol, bom, composing = false;
  let physicalBytes = 0, generation = 0;
  const undo = [], redo = [];
  const dirty = () => core.state() !== clean;
  const confirmDiscard = () => !dirty() || confirm("Discard these edits? Download a copy first if you need them.");

  function stage(value) {
    if (value.length > core.capacity()) return -1;
    const data = bytes.encode(value);
    // TextEncoder replaces an unpaired surrogate with U+FFFD. Never let
    // browser text diverge from the bytes stored by the document.
    if (data.length > core.capacity() || decoder.decode(data) !== value) return -1;
    new Uint8Array(core.memory.buffer, core.buffer(), data.length).set(data);
    return data.length;
  }

  function currentText() {
    const length = core.copyText();
    return decoder.decode(new Uint8Array(core.memory.buffer, core.buffer(), length));
  }

  function position() {
    const offset = editor.selectionDirection === "backward" ? editor.selectionStart : editor.selectionEnd;
    const line = core.lineAt(offset);
    if (line) $("position").textContent = "Ln " + line + ", Col " + core.columnAtLastLine();
  }

  function refresh() {
    $("undo").disabled = !core.canStep(true);
    $("redo").disabled = !core.canStep(false);
    $("modified").hidden = !dirty();
    document.title = (dirty() ? "• " : "") + filename + " · Zircon";
    position();
  }

  function load(name, value) {
    const originalBytes = bytes.encode(value).length;
    const header = value.startsWith("\ufeff");
    if (header) value = value.slice(1);
    const separator = value.match(/\r\n?|\n/)?.[0] || "\n";
    const normalized = value.replace(/\r\n?/g, "\n");
    // A textarea normalizes every line break to LF. Reject mixed line endings
    // rather than silently rewriting the file on export.
    if (normalized.replaceAll("\n", separator) !== value) {
      notice("Mixed line endings. Open a file with uniform line endings.", true);
      return;
    }
    const len = stage(normalized);
    if (len < 0 || !core.openText(len)) {
      notice("Could not open this file. Use UTF-8 text without null bytes, up to 2 MiB.", true);
      return;
    }
    text = editor.value = normalized;
    editor.setSelectionRange(0, 0);
    editor.scrollTop = editor.scrollLeft = 0;
    filename = $("name").textContent = name;
    eol = separator;
    bom = header;
    physicalBytes = originalBytes;
    $("encoding").textContent = "UTF-8" + (bom ? " BOM" : "") + " · " +
      (eol === "\r\n" ? "CRLF" : eol === "\r" ? "CR" : "LF");
    clean = core.state();
    undo.length = redo.length = 0;
    $("search").hidden = true;
    $("find").setAttribute("aria-expanded", "false");
    query.value = "";
    notice();
    refresh();
  }

  function record() {
    const value = editor.value;
    if (value === text) return;
    const edit = difference(text, value);
    const inserted = value.slice(edit.start, edit.inserted);
    const size = stage(inserted);
    // The byte cap applies to the exported file, including a BOM and any
    // extra CR bytes. Count just the changed spans, not the whole document.
    const removed = text.slice(edit.start, edit.end);
    const diskSize = span => bytes.encode(span.replaceAll("\n", eol)).length;
    edit.delta = size < 0 ? 0 : diskSize(inserted) - diskSize(removed);
    if (size < 0 || physicalBytes + edit.delta > core.capacity() ||
        !core.replace(edit.start, edit.end, size)) {
      editor.value = text;
      editor.setSelectionRange(edit.start, edit.end);
      notice("Edit not applied. Use valid UTF-8 without null bytes, up to 2 MiB.", true);
      return;
    }
    // Only caret offsets are kept here. Content history lives in Zircon.
    physicalBytes += edit.delta;
    undo.push(edit);
    if (undo.length > 64) undo.shift();
    redo.length = 0;
    text = value;
    notice();
    refresh();
  }

  function history(backward) {
    if (composing || !core.canStep(backward)) return;
    if (!core.step(backward)) return notice("Could not change history.", true);
    const edit = (backward ? undo : redo).pop();
    (backward ? redo : undo).push(edit);
    physicalBytes += backward ? -edit.delta : edit.delta;
    text = editor.value = currentText();
    const caret = backward ? edit.end : edit.inserted;
    editor.focus();
    editor.setSelectionRange(caret, caret);
    notice();
    refresh();
  }

  function find(backward) {
    if (!query.value) return query.focus();
    const size = stage(query.value);
    const from = backward ? editor.selectionStart : editor.selectionEnd;
    const sensitive = $("case").getAttribute("aria-pressed") === "true";
    const status = size < 0 ? -1 : core.find(size, from, backward, sensitive);
    if (status < 0) return notice("Could not search for this text.", true);
    if (!status) return notice("No match");
    notice(status === 2 ? "Wrapped to " + (backward ? "end" : "start") : "");
    editor.focus();
    editor.setSelectionRange(core.matchStart(), core.matchEnd());
    position();
  }

  function showFind(open) {
    $("search").hidden = !open;
    $("find").setAttribute("aria-expanded", String(open));
    notice();
    if (!open) return editor.focus();
    const selected = text.slice(editor.selectionStart, editor.selectionEnd);
    if (selected && selected.length <= 256 && !selected.includes("\n")) query.value = selected;
    query.focus();
    query.select();
  }

  $("file").onchange = async event => {
    const file = event.target.files[0];
    event.target.value = "";
    if (!file) return;
    const request = ++generation;
    if (file.size > core.capacity()) return notice("File too large. The limit is 2 MiB.", true);
    try {
      const raw = await file.arrayBuffer();
      if (request !== generation) return;
      const value = decoder.decode(raw);
      if (confirmDiscard()) load(file.name, value);
    } catch {
      if (request === generation) notice("Could not read this file as UTF-8.", true);
    }
  };
  $("open").onclick = () => $("file").click();
  $("new").onclick = () => {
    generation++;
    if (confirmDiscard()) {
      load("Untitled.txt", "");
      editor.focus();
    }
  };
  $("download").onclick = () => {
    const output = (bom ? "\ufeff" : "") + currentText().replaceAll("\n", eol);
    const link = document.createElement("a");
    link.href = URL.createObjectURL(new Blob([output], { type: "text/plain;charset=utf-8" }));
    link.download = filename;
    document.body.append(link);
    link.click();
    link.remove();
    setTimeout(() => URL.revokeObjectURL(link.href), 30000);
    // Downloads can be canceled by the browser. Keep the discard guard on.
    notice("Download requested. Check your copy before closing.");
  };
  $("undo").onclick = () => history(true);
  $("redo").onclick = () => history(false);
  $("wrap").onclick = () => { editor.wrap = toggle($("wrap")) ? "soft" : "off"; };
  $("find").onclick = () => showFind($("search").hidden);
  $("close").onclick = () => showFind(false);
  $("case").onclick = () => toggle($("case"));
  $("prev").onclick = () => find(true);
  $("next").onclick = () => find(false);
  query.oninput = () => notice();
  editor.addEventListener("compositionstart", () => { composing = true; });
  editor.addEventListener("compositionend", () => { composing = false; record(); });
  editor.addEventListener("input", () => { if (!composing) record(); });
  editor.addEventListener("beforeinput", event => {
    if (event.cancelable && ["historyUndo", "historyRedo"].includes(event.inputType)) {
      event.preventDefault();
      history(event.inputType === "historyUndo");
    }
  });
  for (const name of ["selectionchange", "select", "keyup", "click"]) editor.addEventListener(name, position);
  document.addEventListener("keydown", event => {
    if (composing || event.isComposing || event.altKey) return;
    const key = event.key.toLowerCase();
    if (event.ctrlKey || event.metaKey) {
      if (key === "f") showFind(true);
      else if (key === "s") $("download").click();
      else if (key === "o") $("open").click();
      else if (key === "g" && !$("search").hidden) find(event.shiftKey);
      else if (event.target === editor && (key === "z" || key === "y")) history(key === "z" && !event.shiftKey);
      else return;
    } else if (key === "escape" && !$("search").hidden) showFind(false);
    else if (event.target === query && key === "enter") find(event.shiftKey);
    else return;
    event.preventDefault();
  });
  window.addEventListener("beforeunload", event => {
    if (!dirty()) return;
    event.preventDefault();
    event.returnValue = true;
  });
  load("Untitled.txt", "");
  editor.disabled = false;
}

(async () => {
  try {
    const data = Uint8Array.from(atob(binary), c => c.charCodeAt(0));
    const { instance } = await WebAssembly.instantiate(data);
    connect(instance.exports);
  } catch {
    notice("Zircon could not start. Open this file in a browser with WebAssembly enabled.", true);
  }
})();
