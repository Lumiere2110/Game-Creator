# 準備済みファイルを作る設定ごとの時間・大きさ・メモリ。1設定=1プロセス。
import sys, time, json, gzip, lzma, platform
from pathlib import Path
import wasmtime as W, wasmtime._ffi as ffi
here = Path(__file__).parent.resolve()
def config(opt, target):
    c = W.Config(); c.epoch_interruption = True; c.wasm_exceptions = True; c.cranelift_opt_level = opt; note = []
    if target:
        for n in ("wasmtime_config_target_set",):
            f = getattr(ffi, n, None)
            if f is None: note.append("no " + n); continue
            r = f(c.ptr(), target.encode()); note.append(f"{n}:{'error' if r else 'ok'}")
    return c, note
def rss():
    ns = {}; src = (here / "feas.py").read_text("utf-8"); a = src.index("def rss()"); exec("import time\n" + src[a:src.index("def timed(")], ns); return ns["rss"]()
mode, opt, target, name = sys.argv[1:5]; target = "" if target == "-" else target
c, note = config(opt, target); e = W.Engine(c); f = here / (name + ".cwasm"); r = {"mode": mode, "opt": opt, "target": target, "note": note}
t = time.perf_counter()
if mode == "make":
    m = W.Module(e, (here / "package/gen/llvm.core.wasm").read_bytes()); r["s"] = round(time.perf_counter() - t, 1); b = m.serialize(); f.write_bytes(b); r["mb"] = len(b) / 1e6; r["peak"] = rss()
    r["gz"] = len(gzip.compress(b, 6)) / 1e6
    if "xz" in sys.argv: r["xz"] = len(lzma.compress(b, preset=3)) / 1e6
else:
    m = W.Module.deserialize_file(e, str(f)); r["load_s"] = round(time.perf_counter() - t, 3)
    import tempfile; w = Path(tempfile.mkdtemp()); (w / "main.c").write_text("#include <stdio.h>\nint main(void){printf(\"%d\\n\", 1);return 0;}\n")
    for i in (1, 2, 3):
        st = W.Store(e); st.set_epoch_deadline(10**6); wc = W.WasiConfig(); wc.argv = ["clang", "--target=wasm32-wasip1", "-std=c17", "-O1", "-c", "main.c", "-o", "main.o"]; wc.stderr_file = str(w / "e"); wc.preopen_dir(str(here / "root/usr"), "/usr", False); wc.preopen_dir(str(w), ".", True)
        st.set_wasi(wc); ln = W.Linker(e); ln.define_wasi(); t = time.perf_counter()
        try: ln.instantiate(st, m).exports(st)["_start"](st)
        except W.ExitTrap as x: r["exit"] = x.code
        r[f"run{i}_s"] = round(time.perf_counter() - t, 3)
    r["ok"] = (w / "main.o").exists(); r["err"] = (w / "e").read_text()[:200]; r["peak"] = rss()
r["cpu"] = platform.processor(); print("PREC", json.dumps(r), flush=True)
