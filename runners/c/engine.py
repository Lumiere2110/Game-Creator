"""wasmtime の設定と動かし方。準備済みのコンパイラを作る道具（tools/c_toolchain）と worker.py の両方が使う。"""

import sys
import threading
import time

import wasmtime

import wasi
import wasmfile

STEP = 0.01  # 時間の上限を確かめる間隔（秒）
TARGETS = {"win32": "x86_64-pc-windows-msvc", "linux": "x86_64-unknown-linux-gnu"}
_TRAPS = {
    "STACK_OVERFLOW": "stack", "MEMORY_OUT_OF_BOUNDS": "memory", "INTERRUPT": "time", "UNREACHABLE": "unreachable",
    "INTEGER_OVERFLOW": "number", "INTEGER_DIVISION_BY_ZERO": "number", "BAD_CONVERSION_TO_INTEGER": "number",
    "TABLE_OUT_OF_BOUNDS": "function", "INDIRECT_CALL_TO_NULL": "function", "BAD_SIGNATURE": "function",
}


def make_engine(portable: bool = False) -> wasmtime.Engine:
    config = wasmtime.Config()
    config.strategy = "cranelift"
    # C に要らない機能は切っておく（公開されている弱点の多くは、こうした機能にある）
    for name in ("threads", "tail_call", "multi_memory", "memory64", "relaxed_simd", "component_model", "function_references", "gc"):
        setattr(config, f"wasm_{name}", False)
    config.epoch_interruption = True
    config.wasm_exceptions = True
    config.memory_init_cow = False  # Linux で一時ファイルを作ろうとして、ファイルを作れない制限とぶつかるため
    if portable:  # どの x86_64 の CPU でも動く命令だけを使う
        config.target = TARGETS[sys.platform]
    return wasmtime.Engine(config)


def start_clock(engine: wasmtime.Engine) -> None:
    def tick() -> None:
        last = time.monotonic()
        while True:
            time.sleep(STEP)
            while time.monotonic() - last >= STEP:
                last += STEP
                engine.increment_epoch()
    threading.Thread(target=tick, daemon=True).start()


def _call(store, function, seconds: float) -> dict:
    """{"exit": 終了コード} か {"trap": 止まった理由, "frames": [場所]}。"""
    store.set_epoch_deadline(max(1, round(seconds / STEP)) + 1)
    try:
        function(store)
        return {"exit": 0}
    except wasi.Stop as stop:
        return {"exit": stop.code} if stop.reason == "exit" else {"trap": stop.reason}
    except wasmtime.Trap as trap:
        code = trap.trap_code
        return {"trap": _TRAPS.get(code.name if code else "", "other"), "frames": [one.module_offset for one in trap.frames[:16]]}


def _start(engine, module, host, memory: int, seconds: float) -> tuple:
    store = wasmtime.Store(engine)
    store.set_limits(memory_size=memory, table_elements=100_000, instances=1, tables=1, memories=1)
    store.set_epoch_deadline(max(1, round(seconds / STEP)) + 1)
    linker = wasmtime.Linker(engine)
    for one in module.imports:
        function = host.function(one.module, one.name)
        if function is None:
            raise wasmfile.BadWasm(f"使えない取り込みです: {one.module}.{one.name}")
        linker.define_func(one.module, one.name, one.type, function, access_caller=True)
    return store, linker.instantiate(store, module).exports(store)


def run_tool(engine, module, argv, files, library, limits) -> dict:
    """コンパイラの道具を1回動かす。files（作業場所）は書き換わる。"""
    host = wasi.ToolHost(argv, files, library, limits["output"], limits["disk"])
    store, exports = _start(engine, module, host, limits["memory"], limits["time"])
    result = _call(store, exports["_start"], limits["time"])
    text = bytes(host.out[1] + host.out[2]).decode("utf-8", "replace")
    return {"exit": None, "trap": None, **result, "text": text}


def run_program(engine, module, stdin: str, limits) -> dict:
    """プレイヤーのプログラムを、まっさらなメモリで1回動かす。"""
    host = wasi.ProgramHost(stdin.encode("utf-8", "replace"), limits["output"])
    store, exports = _start(engine, module, host, limits["memory"], limits["time"])
    result = {"exit": None, "trap": None, "frames": [], **_call(store, exports["_start"], limits["time"])}
    if result["trap"] == "memory" and exports["__stack_pointer"].value(store) < 0:
        result["trap"] = "stack"
    if result["trap"] not in (None, "time", "output"):  # 止まる前の printf が残っていれば書き出す
        try:
            _call(store, exports["__gc_flush"], 0.1)
        except wasmtime.WasmtimeError:
            pass
    return {**result, "stdout": bytes(host.out[1]).decode("utf-8", "replace"), "stderr": bytes(host.out[2]).decode("utf-8", "replace"),
            "report": host.report, "leak": host.leak, "result": bytes(host.result).decode("utf-8", "replace"), "done": host.done}
