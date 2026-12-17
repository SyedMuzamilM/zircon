"""Produce one offline HTML document with a pinned script hash and no network access."""

from base64 import b64encode
from hashlib import sha256
from pathlib import Path
import sys


def main():
    template, style, script, wasm, output = map(Path, sys.argv[1:])
    binary = b64encode(wasm.read_bytes()).decode("ascii")
    js = script.read_text(encoding="utf-8").replace("{{WASM}}", binary)
    digest = b64encode(sha256(js.encode("utf-8")).digest()).decode("ascii")
    html = template.read_text(encoding="utf-8").replace("{{STYLE}}", style.read_text(encoding="utf-8"))
    html = html.replace("{{HASH}}", digest).replace("{{APP}}", js)
    output.write_bytes(html.encode("utf-8"))


if __name__ == "__main__":
    main()
