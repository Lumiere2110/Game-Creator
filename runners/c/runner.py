"""Game Creator の C ランナー（Windows 版と CI）。依頼と結果の形は Python ランナーと同じ。

    依頼: {"protocol": 1, "code": "#include <stdio.h> …", "stdin": "", "timeout": 5}
          "mode": "compile" を付けると、コンパイルとリンクだけを行う
    採点: {"code": …, "cases": [{"name": …, "stdin": …, "stdout": …},
                                {"name": …, "harness": 採点側の C, "result": …}], "forbid_leaks": false}
    結果: {"ok", "stdout", "stderr", "error", "warnings", "leaks", …}

コンパイルも実行も、制限つきの子プロセス（worker.py）の中の wasm で行う。制限が1つでもかけられなければ、
動かさずに kind が environment のエラーを返す。決まりは core.py、隔離の口は wasi.py にある。
"""

import argparse
import base64
import hashlib
import importlib.util
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent


def _load(name: str, path: Path):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    sys.modules[name] = module
    spec.loader.exec_module(module)
    return module


base = _load("gc_python_runner", HERE.parent / "python" / "runner.py")  # 名前が同じ runner.py なので、別の名前で読み込む
sys.path.insert(0, str(HERE))
import core  # noqa: E402

WORKER = HERE / "worker.py"
TOOLCHAIN = HERE / "toolchain"  # 準備済みのコンパイラ。tools/c_toolchain/build.py が作る
TOOL_PROCESS_MEMORY = 1400 << 20  # コンパイラ用の子プロセス全体の上限（wasm の 512 MB と、本体の読み込み）
PROGRAM_PROCESS_MEMORY = 512 << 20
STARTUP_SECONDS = 15.0  # 子プロセスの起動を待つ上限。プログラムの制限時間には入れない


class Unavailable(Exception):
    """C を安全に動かす準備ができない。"""


class StrictLimiter(base.ProcessLimiter):
    """OS の制限を必ずかける。1つでもかけられなければ、子プロセスを始めない。"""

    def popen_kwargs(self) -> dict:
        if sys.platform == "win32":  # Job Object は attach() でかける。失敗すれば OSError になる
            return super().popen_kwargs()
        if not sys.platform.startswith("linux"):
            raise Unavailable("この OS には対応していません")
        parent = os.getpid()
        return {"preexec_fn": lambda: self._strict_preexec(parent)}

    def _strict_preexec(self, parent: int) -> None:
        import ctypes
        import resource

        # RLIMIT_AS は wasmtime の広い予約とぶつかるので、実際に書ける量を数える RLIMIT_DATA を使う
        for kind, value in ((resource.RLIMIT_DATA, self.memory_bytes), (resource.RLIMIT_CPU, self.cpu_seconds),
                            (resource.RLIMIT_FSIZE, 0), (resource.RLIMIT_CORE, 0)):
            resource.setrlimit(kind, (value, value))
            if resource.getrlimit(kind) != (value, value):
                raise OSError("制限をかけられません")
        if ctypes.CDLL(None).prctl(1, 9, 0, 0, 0) != 0 or os.getppid() != parent:  # 親が終われば一緒に終わる
            raise OSError("制限をかけられません")


def _check_toolchain() -> dict:
    """準備済みのコンパイラが、配布した物と同じか確かめる。大きいので、変わっていなければ2回目からは省く。"""
    try:
        manifest = json.loads((TOOLCHAIN / "manifest.json").read_text(encoding="utf-8"))
        seen = [str(TOOLCHAIN)]
        for name, digest in sorted(manifest["files"].items()):
            stat = (TOOLCHAIN / name).stat()
            seen.append(f"{name} {digest} {stat.st_size} {stat.st_mtime_ns}")
    except (OSError, ValueError, KeyError, TypeError, AttributeError) as problem:
        raise Unavailable(f"C の部品がありません（{problem}）") from None
    mark = Path(tempfile.gettempdir()) / f"gc_c_{hashlib.sha256('|'.join(seen).encode('utf-8')).hexdigest()}.ok"
    if not mark.is_file():
        for name, digest in manifest["files"].items():
            with (TOOLCHAIN / name).open("rb") as file:
                if hashlib.file_digest(file, "sha256").hexdigest() != digest:
                    raise Unavailable(f"C の部品が壊れています（{name}）")
        try:
            mark.touch()
        except OSError:
            pass  # 次も確かめ直すだけ
    return manifest


def _run_worker(request: dict, seconds: float, memory: int) -> dict | None:
    """制限つきの子プロセスで1つ動かす。時間内に終わらなければ None。"""
    limiter = StrictLimiter(memory, seconds + STARTUP_SECONDS + 5)  # CPU 時間は予備。先に下の時間切れが効くようにする
    with tempfile.TemporaryDirectory(prefix="gc_c_") as folder:
        proc = None
        try:
            proc = subprocess.Popen([sys.executable, "-I", "-B", "-X", "utf8", str(WORKER)], stdin=subprocess.PIPE,
                                    stdout=subprocess.PIPE, stderr=subprocess.PIPE, cwd=folder, env=base._worker_env(),
                                    **limiter.popen_kwargs())
            limiter.attach(proc)
            out, err = proc.communicate(json.dumps(request).encode("ascii"), timeout=seconds + STARTUP_SECONDS)
        except subprocess.TimeoutExpired:
            return None
        except (OSError, subprocess.SubprocessError) as problem:
            raise Unavailable(f"安全のための制限をかけられません（{problem}）") from None
        finally:
            if proc is not None:
                if proc.poll() is None:
                    proc.kill()
                proc.communicate()
            limiter.close()
    try:
        return json.loads(out)
    except ValueError:
        detail = err.decode("utf-8", "replace").strip()[-1500:]
        raise Unavailable(f"C を動かす部品が止まりました（終了コード {proc.returncode}）{detail}") from None


def _tool(job: dict) -> dict:
    manifest = _check_toolchain()
    answer = _run_worker({
        "op": "tool", "toolchain": str(TOOLCHAIN), "library": [name for name in manifest["files"] if name.startswith("usr/")],
        "files": {name: base64.b64encode(data).decode() for name, data in job["files"].items()},
        "steps": job["steps"], "keep": job["keep"], "limits": core.TOOL_LIMITS,
    }, core.TOOL_LIMITS["time"] * len(job["steps"]), TOOL_PROCESS_MEMORY)
    if answer is None:
        return {"steps": [{"exit": None, "trap": "time", "text": ""}], "files": {}}
    return {"steps": answer["steps"], "files": {name: base64.b64decode(data) for name, data in answer["files"].items()}}


def _program(job: dict) -> dict:
    limits = {**core.PROGRAM_LIMITS, "time": job["timeout"], "total": max(job["timeout"], core.PROGRAM_LIMITS["total"])}
    answer = _run_worker({"op": "program", "wasm": base64.b64encode(job["wasm"]).decode(), "stdins": job["stdins"], "limits": limits},
                         limits["total"], PROGRAM_PROCESS_MEMORY)
    if answer is None:
        return {"runs": [{"exit": None, "trap": "time", "frames": [], "stdout": "", "stderr": "", "report": None, "leak": None,
                          "result": "", "done": False}] * len(job["stdins"])}
    return answer


def handle_request(request: object) -> dict:
    work = core.steps(request)
    answer = None
    try:
        while True:
            job = work.send(answer)
            answer = {"tool": _tool, "program": _program}[job["op"]](job)
    except StopIteration as done:
        return done.value
    except Unavailable as problem:
        print(problem, file=sys.stderr)
        return core.environment("お使いの環境では、C 言語を安全に動かせません。Python やウェブのコースは使えます。", "SandboxUnavailable")


def main(argv: list | None = None) -> None:
    parser = argparse.ArgumentParser(description="Game Creator の C ランナー")
    parser.add_argument("--request-file", help="依頼の JSON ファイル（省略すると標準入力から読む）")
    parser.add_argument("--response-file", help="結果を書く JSON ファイル（省略すると標準出力に書く）")
    parser.add_argument("--session", action="store_true", help="盤面を動かし続ける形。段階11-H で作るまでは、動かせないと答える")
    parser.add_argument("--code-file")
    parser.add_argument("--work-dir")
    args = parser.parse_args(argv)
    if args.session:
        if sys.stdin.buffer.readline():
            sys.stdout.buffer.write(json.dumps({**core.environment(), "op": "init", "elapsed_ms": 0}).encode("ascii") + b"\n")
        return
    request = None
    try:
        text = Path(args.request_file).read_bytes() if args.request_file else sys.stdin.buffer.read()
        request = json.loads(text.decode("utf-8-sig"))
    except (OSError, ValueError) as problem:
        print(f"依頼を読めません: {problem}", file=sys.stderr)
    response = json.dumps(handle_request(request), ensure_ascii=False)
    if args.response_file:
        Path(args.response_file).write_text(response, encoding="utf-8")
    else:
        sys.stdout.buffer.write(response.encode("utf-8") + b"\n")


if __name__ == "__main__":
    main()
