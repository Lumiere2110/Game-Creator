"""制限つきの子プロセス。標準入力から依頼を1つ読み、wasm の隔離の中で動かして、結果を1つ返す。

依頼は親（runner.py）からだけ来る。プレイヤーのコードは、コンパイルも実行も wasm の中でだけ動く。
"""

import base64
import functools
import json
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))


def tool(request: dict) -> dict:
    import wasmtime

    import engine

    root = Path(request["toolchain"])
    library = {}
    for name in request["library"]:
        library["/" + name] = functools.cache((root / name).read_bytes)
    used = engine.make_engine()
    module = wasmtime.Module.deserialize_file(used, str(root / "llvm.cwasm"))
    engine.start_clock(used)
    files = {"/" + name: bytearray(base64.b64decode(data)) for name, data in request["files"].items()}
    steps = []
    for argv in request["steps"]:
        steps.append(engine.run_tool(used, module, argv, files, library, request["limits"]))
        if steps[-1]["exit"] != 0:
            break
    kept = {name: base64.b64encode(files["/" + name]).decode() for name in request["keep"] if "/" + name in files}
    return {"steps": steps, "files": kept}


def program(request: dict) -> dict:
    import wasmtime

    import engine

    used = engine.make_engine()
    module = wasmtime.Module(used, base64.b64decode(request["wasm"]))
    engine.start_clock(used)
    limits, runs, left = request["limits"], [], request["limits"]["total"]
    for stdin in request["stdins"]:
        begin = time.monotonic()
        one = engine.run_program(used, module, stdin, {**limits, "time": max(0.05, min(limits["time"], left))})
        left -= time.monotonic() - begin
        runs.append(one)
    return {"runs": runs}


def main() -> None:
    request = json.loads(sys.stdin.buffer.read())  # 親が制限をかけ終わるまで、ここで待つ
    result = {"tool": tool, "program": program}[request["op"]](request)
    sys.stdout.buffer.write(json.dumps(result).encode("ascii"))


if __name__ == "__main__":
    main()
