import fs from "node:fs"; import path from "node:path"; import zlib from "node:zlib"; import crypto from "node:crypto"; import { execFileSync } from "node:child_process";
const here = path.dirname(new URL(import.meta.url).pathname); const out = here + "/out"; fs.mkdirSync(out, { recursive: true }); const R = {};
const g = here + "/package/gen/"; for (const f of fs.readdirSync(g)) { const b = fs.readFileSync(g + f); R[f] = { mb: b.length / 1e6, gz: zlib.gzipSync(b).length / 1e6, br: f.endsWith("bundle.js") ? 0 : zlib.brotliCompressSync(b, { params: { [zlib.constants.BROTLI_PARAM_QUALITY]: 9 } }).length / 1e6 }; }
console.log(JSON.stringify(R));
execFileSync("python3", ["-c", `import sys,json;sys.path.insert(0,"${here}");import gen_cases as g;json.dump({**g.CASES,"_rt":g.RT},open("${here}/cases.json","w"))`]);
const cases = JSON.parse(fs.readFileSync(here + "/cases.json"));
const t = (n, a) => { R[n] = Math.round(performance.now() - a); console.log(n, R[n], "ms"); };
let a = performance.now(); const wasm = await WebAssembly.compile(fs.readFileSync(g + "llvm.core.wasm")); t("v8_compile_ms", a);
const { commands } = await import(here + "/package/gen/bundle.js");
const run = async (cmd, args, files) => { let err = ""; const d = new TextDecoder(); const s = (b) => { if (b) err += d.decode(b); }; const a = performance.now(); try { const r = await commands[cmd](args, files, { stdout: s, stderr: s }); return { code: 0, files: r, err, ms: Math.round(performance.now() - a) }; } catch (e) { return { code: e.code ?? -1, files: e.files, err: err + (e.code === undefined ? String(e).slice(0, 300) : ""), ms: Math.round(performance.now() - a) }; } };
console.log(await run("clang", ["--version"], {}));
const B = ["--target=wasm32-wasip1", "-std=c17", "-Wall", "-Wextra", "-pedantic-errors", "-fno-color-diagnostics", "-O1", "-fsanitize=undefined", "-fno-sanitize-recover=undefined", "-fno-sanitize=alignment"];
R.cases = {};
for (const n of ["ok_hello", "ok_hello", "c_semicolon", "c_undeclared", "ok_stdin", "c_type", "s_include_host"]) { const r = await run("clang", [...B, "-c", "main.c", "-o", "main.o"], { "main.c": cases[n] }); const o = r.files?.["main.o"]; R.cases[n] = { code: r.code, ms: r.ms, err: r.err.slice(0, 600), sha: o ? crypto.createHash("sha256").update(o).digest("hex").slice(0, 16) : "" }; console.log(n, JSON.stringify(R.cases[n])); }
const d = await run("clang", ["--target=wasm32-wasip1", "-std=c17", "-O1", "main.c", "-o", "main.wasm"], { "main.c": cases.ok_hello }); console.log("driver link", d.code, d.ms, d.err.slice(0, 400), d.files?.["main.wasm"]?.length); R.driver_link = { code: d.code, ms: d.ms };
R.rss_mb = Math.round(process.resourceUsage().maxRSS / 1024); console.log("rss", R.rss_mb);
fs.writeFileSync(out + "/result.json", JSON.stringify(R, null, 1));
