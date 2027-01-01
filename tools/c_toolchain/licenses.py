"""C のコンパイラと wasmtime に入っている部品の、ライセンスの原文を集める（CI の Linux で動かす。cargo と git が要る）。

    python tools/c_toolchain/licenses.py <書き出すファイル>

原文が見つからない部品が1つでもあれば失敗する。その部品を確かめるまで配布しない。
"""

import json
import re
import subprocess
import sys
import tempfile
import urllib.request
from pathlib import Path

RAW = "https://raw.githubusercontent.com/"
WASMTIME = "v51.0.0"  # runners/c/requirements.txt と同じ版
YOWASP = "develop"
LLVM = "llvmorg-22.1.6"
# 配られている部品に原文が入っていないもの。作者のリポジトリにある原文を使う（2027-01-02 に確かめた）
UPSTREAM = {
    "codespan-reporting": "brendanzab/codespan/v0.11.1/LICENSE",
    "fxprof-processed-profile": "mstange/samply/main/LICENSE-MIT",
    "ittapi": "intel/ittapi/master/LICENSES/BSD-3-Clause.txt",
    "ittapi-sys": "intel/ittapi/master/LICENSES/BSD-3-Clause.txt",
    "souper-ir": "rust-lang/rust/main/LICENSE-APACHE",  # 作者の所にも原文がない。宣言は「MIT か Apache-2.0」なので、Apache-2.0 の共通の原文を付ける
    "wast": "bytecodealliance/wasm-tools/main/LICENSE-Apache-2.0_WITH_LLVM-exception",
}
NAMES = re.compile(r"^(licen[sc]e|copying|copyright|notice|unlicense)", re.I)


def fetch(url: str) -> str:
    with urllib.request.urlopen(url, timeout=60) as response:
        return response.read().decode("utf-8", "replace")


def run(*command, **options) -> str:
    return subprocess.run(command, check=True, capture_output=True, text=True, **options).stdout


def crates(folder: Path) -> list:
    """wasmtime の Python 版に入る Rust の部品（Windows と Linux）。[(名前, 版, ライセンス, 場所)]"""
    found = {}
    for target in ("x86_64-pc-windows-msvc", "x86_64-unknown-linux-gnu"):
        data = json.loads(run("cargo", "metadata", "--locked", "--format-version", "1", "--filter-platform", target,
                              "--manifest-path", str(folder / "crates/c-api/Cargo.toml")))
        packages = {one["id"]: one for one in data["packages"]}
        nodes = {one["id"]: one for one in data["resolve"]["nodes"]}
        waiting = [next(key for key, one in packages.items() if one["name"] == "wasmtime-c-api-impl")]
        while waiting:
            key = waiting.pop()
            if key in found:
                continue
            found[key] = packages[key]
            waiting += [dep["pkg"] for dep in nodes[key]["deps"] if any(kind["kind"] != "dev" for kind in dep["dep_kinds"])]
    return sorted((one["name"], one["version"], one["license"] or "", Path(one["manifest_path"]).parent) for one in found.values())


def main() -> int:
    parts, texts, problems = [], {}, []

    def add(title: str, text: str) -> None:
        texts.setdefault(text.strip(), []).append(title)

    for title, url in (("LLVM（Clang・LLD・compiler-rt）", f"{RAW}llvm/llvm-project/{LLVM}/llvm/LICENSE.TXT"),
                       ("Clang", f"{RAW}llvm/llvm-project/{LLVM}/clang/LICENSE.TXT"),
                       ("LLD", f"{RAW}llvm/llvm-project/{LLVM}/lld/LICENSE.TXT"),
                       ("compiler-rt", f"{RAW}llvm/llvm-project/{LLVM}/compiler-rt/LICENSE.TXT"),
                       ("YoWASP Clang", f"{RAW}YoWASP/clang/{YOWASP}/LICENSE.txt"),
                       ("wasmtime（Python 版）", f"{RAW}bytecodealliance/wasmtime-py/{WASMTIME[1:]}/LICENSE"),
                       ("Rust の標準ライブラリ", f"{RAW}rust-lang/rust/main/COPYRIGHT"),
                       ("Rust の標準ライブラリ（MIT）", f"{RAW}rust-lang/rust/main/LICENSE-MIT")):
        add(title, fetch(url))
    with tempfile.TemporaryDirectory() as place:
        folder = Path(place)
        commit = json.loads(fetch("https://api.github.com/repos/YoWASP/clang/contents/wasi-libc-src"))["sha"]
        libc = folder / "wasi-libc"
        run("git", "init", "-q", str(libc))
        run("git", "fetch", "-q", "--depth", "1", "https://github.com/WebAssembly/wasi-libc", commit, cwd=libc)
        run("git", "checkout", "-q", "FETCH_HEAD", cwd=libc)
        files = [path for path in libc.rglob("*") if path.is_file() and NAMES.match(path.name) and ".git" not in path.parts]
        for path in files:
            add(f"wasi-libc（{path.relative_to(libc)}）", path.read_text("utf-8", "replace"))
        if not any("musl" in str(path) for path in files):
            problems.append("musl のライセンスが見つかりません")
        run("git", "clone", "-q", "--depth", "1", "--branch", WASMTIME, "https://github.com/bytecodealliance/wasmtime", str(folder / "wasmtime"))
        for name, version, license_name, path in crates(folder / "wasmtime"):
            parts.append(f"{name} {version}（{license_name}）")
            own = [one for one in sorted(path.iterdir()) if one.is_file() and NAMES.match(one.name)]
            if not own and (folder / "wasmtime") in path.parents:
                own = [folder / "wasmtime" / "LICENSE"]
            if not own and name in UPSTREAM and license_name:
                add(f"{name} {version}（{license_name}）", fetch(RAW + UPSTREAM[name]))
                continue
            if not own or not license_name:
                problems.append(f"{name} {version}（{license_name}）のライセンスの原文が見つかりません: {path}")
            for one in own:
                add(f"{name} {version}（{one.name}）", one.read_text("utf-8", "replace"))
    line = "=" * 64
    Path(sys.argv[1]).write_text("\n\n".join(f"{line}\n" + "\n".join(titles) + f"\n{line}\n\n{text}" for text, titles in texts.items()), encoding="utf-8")
    print(f"Rust の部品 {len(parts)} 個、原文 {len(texts)} 種類、{Path(sys.argv[1]).stat().st_size / 1e3:.0f} KB、見つからないもの {len(problems)} 個")
    print("\n".join(problems))
    return 1 if problems else 0


if __name__ == "__main__":
    for stream in (sys.stdout, sys.stderr):
        stream.reconfigure(encoding="utf-8", errors="replace")
    sys.exit(main())
