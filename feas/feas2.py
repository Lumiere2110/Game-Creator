import os; os.environ["WASMTIME_BACKTRACE_DETAILS"] = "1"
from pathlib import Path
src = (Path(__file__).parent / "feas.py").read_text("utf-8").split("for name, src in CASES.items()")[0]
src = src.replace('len(gzip.compress(core, 6))', '0').replace('len(gzip.compress(ser, 6))', '0')
exec(compile(src, "feas.py", "exec"))
COV = r"""
static void chk(uintptr_t a) { for (struct head *h = all; h; h = h->next) { uintptr_t b = (uintptr_t)(h + 1); if (a >= b && a < b + h->size) { if (h->freed) { fflush(stdout); fprintf(stderr, "GCERR use_after_free\n"); __builtin_trap(); } return; } } }
#define CV(n) void __sanitizer_cov_load##n(void *p) { chk((uintptr_t)p); } void __sanitizer_cov_store##n(void *p) { chk((uintptr_t)p); }
CV(1) CV(2) CV(4) CV(8) CV(16)
"""
w = Path(tempfile.mkdtemp()); (w / "main.c").write_text(RT + COV); r = tool(["clang", *BASE, "-O1", "-c", "main.c", "-o", "main.o"], w); print("rt2", r)
if r[0] == 0: shutil.copy(w / "main.o", RTO)
NB = ["-fno-builtin-malloc", "-fno-builtin-free", "-fno-builtin-calloc", "-fno-builtin-realloc"]
V = {"O1nb": ("-O1", NB), "O0": ("-O0", []), "O1nb_cov": ("-O1", NB + ["-g", "-fsanitize-coverage=trace-pc-guard,trace-loads,trace-stores"]), "O1nb_cov2": ("-O1", NB + ["-g", "-Xclang", "-fsanitize-coverage-trace-loads", "-Xclang", "-fsanitize-coverage-trace-stores", "-Xclang", "-fsanitize-coverage-type=3"]), "O1nb_kasan": ("-O1", NB + ["-g", "-fsanitize=kernel-address"])}
names = ["ok_hello", "r_double_free", "r_leak", "r_uaf", "r_heap_over", "r_oob_ptr", "r_null", "c_uninit", "c_return", "r_uninit_run", "r_wild", "l_memory", "l_bigstatic", "r_recurse"]
W0 = list(WARN)
for v, (opt, ex) in V.items():
    WARN[:] = W0 + ex
    for n in names:
        try:
            w, c, l = build(CASES[n], opt=opt); p = w / "main.wasm"; e = {"c": c[0], "cs": round(c[2], 3), "l": l and l[0], "diag": "" if c[0] == 0 else c[1][:300], "ld": l[1][:300] if l and l[0] else "", "kb": p.stat().st_size // 1024 if p.exists() else 0, "run": run(p) if p.exists() else None}
        except Exception as x: e = {"x": str(x)[:300]}
        print("V2", v, n, json.dumps(e, ensure_ascii=False), flush=True)
        if c[0] != 0 and n == "ok_hello": break
WARN[:] = W0
for a in (["llvm-symbolizer", "--version"], ["llvm-dwarfdump", "--version"], ["llvm-objdump", "--version"], ["opt", "--version"], ["llc", "--version"], ["ld.lld", "--version"], ["wasm-opt", "--version"], ["clang-format", "--version"]): w = Path(tempfile.mkdtemp()); print("TOOL", a[0], repr(tool(a, w)[:2])[:160])
