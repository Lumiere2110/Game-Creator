"""C のコンパイラを取ってきて、runners/c/toolchain/ に準備済みの形で置く。

    python tools/c_toolchain/build.py [--out フォルダ] [--download フォルダ]

- 取ってくるのは、版と中身のハッシュを固定した @yowasp/clang（wasm になった Clang）だけ。
- C に要るヘッダーとライブラリだけを残し、見張り用のライブラリ（runners/c/lib）をコンパイルして足す。
- 最初の変換に 20〜40 秒と約 2 GB のメモリを使うので、配布する物は CI で作る。
"""

import argparse
import base64
import hashlib
import json
import shutil
import sys
import tarfile
import time
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path[:0] = [str(ROOT / "runners" / "c"), str(ROOT / "runners" / "python")]

import core  # noqa: E402
import engine  # noqa: E402

VERSION = "22.0.0-git20695-13"
URL = f"https://registry.npmjs.org/@yowasp/clang/-/clang-{VERSION}.tgz"
SHA512 = "nNIUdoQKrttdSEvO7gpkgczB1fhRtiWEqxYNJHloD9EBf0HBu1bvcYnkTYTmUacXDItRGTFWnogWKnfSe+04Cg=="
HEADERS = {"float.h", "inttypes.h", "iso646.h", "limits.h", "stdalign.h", "stdarg.h", "stdatomic.h", "stdbool.h", "stdckdint.h",
           "stddef.h", "stdint.h", "stdnoreturn.h", "tgmath.h"}


def download(folder: Path) -> Path:
    path = folder / f"clang-{VERSION}.tgz"
    if not path.is_file():
        folder.mkdir(parents=True, exist_ok=True)
        with urllib.request.urlopen(URL, timeout=120) as response:
            path.write_bytes(response.read())
    if base64.b64encode(hashlib.sha512(path.read_bytes()).digest()).decode() != SHA512:
        raise SystemExit("取ってきたコンパイラの中身が、決めたハッシュと違います")
    return path


def is_needed(name: str) -> bool:
    folder, _, file = name.rpartition("/")
    if "/c++/" in name or "/eh" in folder:
        return False
    return ("/" + name in {core.BUILTINS, *(core.LIB + one for one in core.LIBRARY_FILES)}
            or "/include/wasm32-wasip1/" in name
            or ("/lib/clang/" in name and "/include" in folder and (file in HEADERS or file.startswith("__std"))))


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--out", type=Path, default=ROOT / "runners" / "c" / "toolchain")
    parser.add_argument("--download", type=Path, default=ROOT / "build" / "c_download")
    args = parser.parse_args()
    import wasmtime

    begin = time.monotonic()
    out = args.out
    if out.exists():
        if any(out.iterdir()) and not (out / "manifest.json").is_file():
            raise SystemExit(f"{out} は、この道具が作ったフォルダではないようです")
        shutil.rmtree(out)
    out.mkdir(parents=True)
    with tarfile.open(download(args.download)) as package:
        core_wasm = package.extractfile("package/gen/llvm.core.wasm").read()
        with tarfile.open(fileobj=package.extractfile("package/gen/llvm-resources.tar")) as resources:
            for one in resources:
                name = "usr/" + one.name.removeprefix("./")
                if one.isfile() and ".." not in name and is_needed(name):
                    (out / name).parent.mkdir(parents=True, exist_ok=True)
                    (out / name).write_bytes(resources.extractfile(one).read())
    used = engine.make_engine(portable=True)
    module = wasmtime.Module(used, core_wasm)
    (out / "llvm.cwasm").write_bytes(module.serialize())
    engine.start_clock(used)

    library = {"/" + str(path.relative_to(out)).replace("\\", "/"): path.read_bytes for path in out.rglob("*") if path.suffix != ".cwasm"}
    source = ROOT / "runners" / "c" / "lib"
    for name in ("gc_rt", "gc_test_main"):
        files = {"/" + path.name: bytearray(path.read_bytes().replace(b"\r\n", b"\n")) for path in source.iterdir()}
        result = engine.run_tool(used, module, [*core.COMPILE_LIBRARY, "-c", f"{name}.c", "-o", f"{name}.o"], files, library,
                                 {**core.TOOL_LIMITS, "time": 60})
        if result["exit"] != 0:
            raise SystemExit(f"{name}.c をコンパイルできません\n{result}")
        (out / core.LIB.strip("/") / f"{name}.o").write_bytes(files[f"/{name}.o"])
    include = next(path.parent for path in out.rglob("stdio.h"))
    shutil.copyfile(source / "gc_test.h", include / "gc_test.h")

    missing = [one for one in (core.BUILTINS, *(core.LIB + name for name in core.LIBRARY_FILES)) if not (out / one.strip("/")).is_file()]
    if missing:
        raise SystemExit(f"足りないファイルがあります: {missing}")
    files = {str(path.relative_to(out)).replace("\\", "/"): hashlib.sha256(path.read_bytes()).hexdigest()
             for path in sorted(out.rglob("*")) if path.is_file()}
    (out / "manifest.json").write_text(json.dumps({"version": VERSION, "files": files}, indent=1), encoding="utf-8")
    size = sum(path.stat().st_size for path in out.rglob("*") if path.is_file())
    print(f"準備ができました: {len(files)} 個、{size / 1e6:.0f} MB、{time.monotonic() - begin:.0f} 秒")


if __name__ == "__main__":
    main()
