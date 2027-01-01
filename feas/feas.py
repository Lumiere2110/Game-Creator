import gzip, hashlib, json, os, platform, shutil, sys, tarfile, tempfile, threading, time
from pathlib import Path
import wasmtime as W
sys.path.insert(0, str(Path(__file__).parent))
from gen_cases import CASES, RT, TICK
here = Path(__file__).parent.resolve(); gen = here / "package/gen"; out = here / "out"; out.mkdir(exist_ok=True)
R = {"os": platform.platform(), "cases": {}}
def rss():
    try:
        import resource; return resource.getrusage(resource.RUSAGE_SELF).ru_maxrss // 1024
    except ImportError:
        import ctypes, ctypes.wintypes as w
        class C(ctypes.Structure): _fields_ = [("cb", w.DWORD), ("pf", w.DWORD)] + [(n, ctypes.c_size_t) for n in "peak ws a b c d pagefile peakpage".split()]
        c = C(); c.cb = ctypes.sizeof(c); k = ctypes.windll.kernel32; k.GetCurrentProcess.restype = w.HANDLE
        ctypes.windll.psapi.GetProcessMemoryInfo(w.HANDLE(k.GetCurrentProcess()), ctypes.byref(c), c.cb); return c.peak // 1048576
def timed(name, f):
    t = time.perf_counter(); v = f(); R[name] = round(time.perf_counter() - t, 3); print(name, R[name], "s", flush=True); return v
cfg = W.Config(); cfg.epoch_interruption = True
try: cfg.wasm_exceptions = True
except Exception as e: print("exc", e)
eng = W.Engine(cfg)
core = (gen / "llvm.core.wasm").read_bytes()
R["wasm_mb"] = len(core) / 1e6; R["wasm_gz_mb"] = len(gzip.compress(core, 6)) / 1e6
mod = timed("clang_jit_compile_s", lambda: W.Module(eng, core))
ser = timed("clang_serialize_s", mod.serialize); R["cwasm_mb"] = len(ser) / 1e6; (here / "llvm.cwasm").write_bytes(ser)
R["cwasm_gz_mb"] = len(gzip.compress(ser, 6)) / 1e6
del ser
mod = timed("clang_deserialize_file_s", lambda: W.Module.deserialize_file(eng, str(here / "llvm.cwasm")))
R["imports"] = sorted({i.module + "." + i.name for i in mod.imports}); R["exports"] = [e.name for e in mod.exports]
print(R["imports"], R["exports"])
# 資源から C に要るものだけ
root = here / "root"; full = here / "fullroot"
with tarfile.open(gen / "llvm-resources.tar") as t: t.extractall(full / "usr", filter="data")
files = [(str(p.relative_to(full)).replace("\\", "/"), p.stat().st_size) for p in full.rglob("*") if p.is_file()]
(out / "resources.txt").write_text("\n".join(f"{s:>10} {n}" for n, s in sorted(files)), encoding="utf-8")
print("resources", len(files), sum(s for _, s in files) / 1e6, sorted(files, key=lambda x: -x[1])[:25])
keep = [n for n, s in files if ("/lib/" in n and n.rsplit("/", 1)[1] in ("crt1-command.o", "crt1-reactor.o", "libc.a", "libm.a", "libclang_rt.builtins.a", "libc-printscan-long-double.a")) or ("/include/wasm32-wasip1/" in n and "/c++/" not in n) or n.rsplit("/", 1)[1] in ("float.h", "inttypes.h", "iso646.h", "limits.h", "stdalign.h", "stdarg.h", "stdatomic.h", "stdbool.h", "stdckdint.h", "stddef.h", "stdint.h", "stdnoreturn.h", "tgmath.h") or "/include/__std" in n]
for n in keep: (root / n).parent.mkdir(parents=True, exist_ok=True); shutil.copy(full / n, root / n)
R["c_resources_mb"] = sum(s for n, s in files if n in set(keep)) / 1e6

class Ticker:
    def __init__(s, secs): s.t = threading.Timer(secs, eng.increment_epoch); s.t.daemon = True
    def __enter__(s): s.t.start()
    def __exit__(s, *a): s.t.cancel()
def tool(argv, work, secs=20, mem=768 << 20):
    """コンパイラを1回動かす。見えるのは /usr（読み取り）と /work だけ。"""
    st = W.Store(eng); st.set_limits(memory_size=mem); st.set_epoch_deadline(1)
    wc = W.WasiConfig(); wc.argv = argv; e = tempfile.mktemp(); wc.stderr_file = e; o = tempfile.mktemp(); wc.stdout_file = o
    wc.preopen_dir(str(root / "usr"), "/usr", False); wc.preopen_dir(str(work), ".", True)
    st.set_wasi(wc); ln = W.Linker(eng); ln.define_wasi(); code = 0; why = ""
    t = time.perf_counter()
    try:
        inst = ln.instantiate(st, mod)
        with Ticker(secs): inst.exports(st)["_start"](st)
    except W.ExitTrap as x: code = x.code
    except Exception as x: code = -1; why = str(x)[:300]
    dt = time.perf_counter() - t
    try: m = inst.exports(st)["memory"].data_len(st) / 1e6
    except Exception: m = 0
    st.close() if hasattr(st, "close") else None
    return code, (Path(o).read_text("utf-8", "replace") + Path(e).read_text("utf-8", "replace") + why), dt, m
BASE = ["--target=wasm32-wasip1", "-std=c17"]
WARN = ["-Wall", "-Wextra", "-pedantic-errors", "-fno-color-diagnostics"]
SAN = ["-fsanitize=undefined", "-fno-sanitize-recover=undefined", "-fno-sanitize=alignment"]
for argv in (["llvm", "clang", "--version"], ["clang", "--version"], ["llvm", "wasm-ld", "--version"], ["wasm-ld", "--version"]):
    w = Path(tempfile.mkdtemp()); print(argv, tool(argv, w))
    if argv == ["clang", "--version"]: print("dump", tool(["clang", *BASE, "-v", "-E", "none.c"], w)[1][:2000])
libs = {p.name: "/" + str(p.relative_to(root)).replace("\\", "/") for p in root.rglob("*") if p.suffix in (".a", ".o")}
print(sorted(libs.items()))
def pick(name, pref="wasm32-wasip1"):
    c = ["/" + str(p.relative_to(root)).replace("\\", "/") for p in root.rglob(name)]
    c = [x for x in c if pref + "/" in x or "wasi" in x] or c
    return next((x for x in c if "/wasm32-wasip1/" in x), c[0] if c else None)
inc = pick("stdio.h"); CRT, LIBC, BI = pick("crt1-command.o"), pick("libc.a"), (pick("libclang_rt.builtins*.a") or pick("libclang_rt*.a"))
print("use", inc, CRT, LIBC, BI)
def build(src, san=True, extra_ld=(), secs=20, mem=768 << 20, opt="-O1"):
    w = Path(tempfile.mkdtemp()); (w / "main.c").write_text(src, encoding="utf-8")
    c = tool(["clang", *BASE, *WARN, *(SAN if san else []), opt, "-c", "main.c" if False else "main.c", "-o", "main.o"], w, secs, mem)
    if c[0] != 0: return w, c, None
    if san and RTO.exists(): shutil.copy(RTO, w / "rt.o")
    l = tool(["wasm-ld", CRT, "main.o", *(["rt.o", "--wrap=malloc", "--wrap=free"] if san else []), LIBC, BI, "--stack-first", "-z", "stack-size=262144", "--max-memory=67108864", *extra_ld, "-o", "main.wasm"], w, secs, mem)
    return w, c, l
class Stop(Exception): pass
def run(path, stdin=b"", secs=2.0, mem=64 << 20, cap=100000):
    """プレイヤーのプログラム。WASI は自作の最小のものだけを渡す（ファイルの口は無い）。"""
    st = W.Store(eng); st.set_limits(memory_size=mem, instances=1, memories=1, tables=1, table_elements=10000); st.set_epoch_deadline(1)
    I, L = W.ValType.i32(), W.ValType.i64(); buf = {1: bytearray(), 2: bytearray()}; inp = bytearray(stdin); ln = W.Linker(eng); code = {}
    def M(c): return c.get("memory")
    def rd(c, p, n): return bytes(M(c).read(c, p, p + n))
    def wr(c, p, b): M(c).write(c, b, p)
    def u32(c, p): return int.from_bytes(rd(c, p, 4), "little")
    def fd_write(c, fd, iov, n, ret):
        if fd not in buf: return 8
        tot = 0
        for i in range(n):
            d = rd(c, u32(c, iov + 8 * i), u32(c, iov + 8 * i + 4)); buf[fd] += d; tot += len(d)
            if len(buf[1]) + len(buf[2]) > cap: code["why"] = "output_limit"; raise Stop("output_limit")
        wr(c, ret, tot.to_bytes(4, "little")); return 0
    def fd_read(c, fd, iov, n, ret):
        if fd != 0: return 8
        d = bytes(inp[:u32(c, iov + 4)]); del inp[:len(d)]; wr(c, u32(c, iov), d) if d else None; wr(c, ret, len(d).to_bytes(4, "little")); return 0
    def fdstat(c, fd, p): 
        if fd > 2: return 8
        wr(c, p, bytes([2, 0, 0, 0, 0, 0, 0, 0]) + b"\xff" * 16); return 0
    def pexit(c, v): code["exit"] = v; raise Stop("exit")
    def zero2(c, a, b): wr(c, a, bytes(4)); wr(c, b, bytes(4)); return 0
    fns = {"fd_write": ([I]*4, [I], fd_write), "fd_read": ([I]*4, [I], fd_read), "fd_fdstat_get": ([I]*2, [I], fdstat), "proc_exit": ([I], [], pexit),
           "args_sizes_get": ([I]*2, [I], zero2), "environ_sizes_get": ([I]*2, [I], zero2), "args_get": ([I]*2, [I], lambda c, a, b: 0), "environ_get": ([I]*2, [I], lambda c, a, b: 0),
           "fd_close": ([I], [I], lambda c, a: 0), "fd_seek": ([I, L, I, I], [I], lambda c, *a: 70), "fd_prestat_get": ([I]*2, [I], lambda c, *a: 8), "fd_prestat_dir_name": ([I]*3, [I], lambda c, *a: 8),
           "fd_fdstat_set_flags": ([I]*2, [I], lambda c, *a: 8), "path_open": ([I]*5 + [L, L, I, I], [I], lambda c, *a: 76), "clock_time_get": ([I, L, I], [I], lambda c, a, b, p: (wr(c, p, bytes(8)), 0)[1])}
    for k, (p, r, f) in fns.items(): ln.define_func("wasi_snapshot_preview1", k, W.FuncType(p, r), f, access_caller=True)
    t = time.perf_counter(); why = ""
    try:
        m = W.Module(eng, path.read_bytes()); t1 = time.perf_counter(); inst = ln.instantiate(st, m)
        with Ticker(secs): inst.exports(st)["_start"](st)
        code.setdefault("exit", 0)
    except Exception as x:
        if "exit" not in code: why = code.get("why") or str(x).strip()[:400]
    return {"exit": code.get("exit"), "out": bytes(buf[1][:200]).decode("utf-8", "replace"), "err": bytes(buf[2][:300]).decode("utf-8", "replace"), "why": why, "s": round(time.perf_counter() - t, 3)}
RTO = here / "rt.o"
w = Path(tempfile.mkdtemp()); (w / "main.c").write_text(RT); r = tool(["clang", *BASE, "-O1", "-c", "main.c", "-o", "main.o"], w); print("rt", r)
if r[0] == 0: shutil.copy(w / "main.o", RTO)
for name, src in CASES.items():
    lim = dict(secs=8) if name.startswith("b_") else {}
    w, c, l = build(src, **lim); e = {"compile_exit": c[0], "compile_s": round(c[2], 3), "compile_mem_mb": round(c[3]), "diag": c[1][:1500]}
    if l: e |= {"link_exit": l[0], "link_s": round(l[2], 3), "link_diag": l[1][:600]}
    p = w / "main.wasm"
    if p.exists():
        e["wasm_kb"] = p.stat().st_size // 1024; e["sha"] = hashlib.sha256(p.read_bytes()).hexdigest()[:16]; e["run"] = run(p, b"21\n")
    ob = w / "main.o"; e["osha"] = hashlib.sha256(ob.read_bytes()).hexdigest()[:16] if ob.exists() else ""
    e["work_mb"] = round(sum(f.stat().st_size for f in w.iterdir()) / 1e6, 1)
    R["cases"][name] = e; print("==", name, json.dumps(e, ensure_ascii=False)[:900], flush=True); shutil.rmtree(w, ignore_errors=True)
# ゲームのティック
w, c, l = build(TICK, extra_ld=["--export=gc_update"]); print(c, l)
try:
    st = W.Store(eng); st.set_epoch_deadline(10**9); ln = W.Linker(eng); m = W.Module(eng, (w / "main.wasm").read_bytes())
    for i in m.imports: ln.define_func(i.module, i.name, i.type, (lambda *a: 0) if len(i.type.results) else (lambda *a: None))
    inst = ln.instantiate(st, m); f = inst.exports(st)["gc_update"]; t = time.perf_counter()
    for i in range(1000): v = f(st, 3)
    R["tick_us"] = round((time.perf_counter() - t) * 1000, 1); R["tick_state"] = v
except Exception as x: R["tick_err"] = str(x)[:400]
R["peak_rss_mb"] = rss()
(out / "result.json").write_text(json.dumps(R, ensure_ascii=False, indent=1), encoding="utf-8")
print(json.dumps({k: v for k, v in R.items() if k != "cases"}, ensure_ascii=False))
