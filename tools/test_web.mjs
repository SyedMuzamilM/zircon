// Exercise the exact Wasm bytes shipped in the standalone file, without npm.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { createHash } from "node:crypto";

const html = readFileSync(process.argv[2], "utf8");
const script = html.match(/<script>([\s\S]+)<\/script>/)[1];
const digest = createHash("sha256").update(script).digest("base64");
assert.ok(html.includes("'sha256-" + digest + "'"));
const data = Buffer.from(script.match(/const binary = "([^"]+)";/)[1], "base64");
const module = await WebAssembly.compile(data);
assert.deepEqual(WebAssembly.Module.imports(module), []);
const core = (await WebAssembly.instantiate(module)).exports;

function stage(value) {
  const bytes = Buffer.from(value);
  new Uint8Array(core.memory.buffer, core.buffer(), bytes.length).set(bytes);
  return bytes.length;
}

function text() {
  const length = core.copyText();
  return Buffer.from(core.memory.buffer, core.buffer(), length).toString();
}

const sample = "A😀日\nfox FOX";
assert.equal(core.openText(stage(sample)), 1);
assert.equal(core.replace(2, 3, stage("bad")), 0); // inside a surrogate pair
assert.equal(core.replace(500, 501, stage("bad")), 0);
assert.equal(core.replace(2, 1, stage("bad")), 0);
assert.equal(core.openText(stage([0xff])), 0);
assert.equal(core.openText(stage("a\0b")), 0);
assert.equal(text(), sample);
assert.equal(core.lineAt(6), 2);
assert.equal(core.columnAtLastLine(), 2);
assert.equal(core.find(stage("fox"), 0, true, false), 2);
assert.deepEqual([core.matchStart(), core.matchEnd()], [9, 12]);
assert.equal(core.find(stage("fox"), 12, false, true), 2);
assert.deepEqual([core.matchStart(), core.matchEnd()], [5, 8]);
assert.equal(core.find(stage("😀日"), 4, true, true), 1);
assert.deepEqual([core.matchStart(), core.matchEnd()], [1, 4]);
assert.equal(core.find(stage(""), 0, false, false), 0);
assert.equal(core.find(stage("absent"), 0, true, true), 0);
assert.equal(core.find(stage("a"), 2, false, true), -1);
assert.equal(core.find(stage("a"), 99, true, true), -1);
assert.equal(core.find(stage([0xff]), 0, true, true), -1);

const clean = core.state();
assert.equal(core.replace(1, 3, stage("🌐")), 1);
assert.equal(text(), "A🌐日\nfox FOX");
assert.equal(core.step(true), 1);
assert.equal(core.state(), clean);
assert.equal(text(), sample);
assert.equal(core.step(false), 1);
assert.equal(text(), "A🌐日\nfox FOX");

const limit = core.capacity();
assert.equal(core.openText(stage("x".repeat(limit))), 1);
assert.equal(core.replace(limit, limit, stage("y")), 0);
assert.equal(core.openText(limit + 1), 0);
assert.equal(text().length, limit);
assert.equal(core.replace(4094, 4101, stage("needle")), 1);
assert.equal(core.find(stage("needle"), limit - 1, true, true), 1);
assert.equal(core.matchStart(), 4094);
assert.equal(core.openText(0), 1);
assert.equal(text(), "");
assert.equal(core.canStep(true), 0);
assert.equal(core.canStep(false), 0);
console.log("Zircon web: packaged core, validation, Unicode, wrapping, history and capacity passed");
