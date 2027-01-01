// C のコンパイラと、できたプログラムを、ブラウザーの WebAssembly の中で動かす Web Worker。
// role が "tool" ならコンパイラ、"program" ならプレイヤーのプログラム。何を動かすかは runners/c/core.py が決める。
// 隔離の口の中身は、Windows 版の runners/c/wasi.py と同じにする（tests/web/c_runner.mjs が、結果が同じことを確かめる）。
(() => {
  const OK = 0, BADF = 8, EXIST = 20, FAULT = 21, INVAL = 28, ISDIR = 31, NOENT = 44, NOTDIR = 54, PERM = 63, SPIPE = 70, NOTCAPABLE = 76;
  const MAX_VECTORS = 1024; // 一度に渡せる場所の数。多すぎる指定で、外側のメモリを使い切らせない
  const CHARACTER = 2, DIRECTORY = 3, REGULAR = 4;
  const encode = (text) => new TextEncoder().encode(text);
  const decode = (bytes) => new TextDecoder("utf-8", { ignoreBOM: true }).decode(bytes);
  const fromBase64 = (text) => Uint8Array.from(atob(text), (one) => one.charCodeAt(0));
  const toBase64 = (bytes) => {
    let text = "";
    for (let at = 0; at < bytes.length; at += 32768) text += String.fromCharCode(...bytes.subarray(at, at + 32768));
    return btoa(text);
  };
  Error.stackTraceLimit = 16;

  class Stop extends Error { constructor(reason, code = null) { super(reason); this.reason = reason; this.code = code; } }
  class Fault extends Error {}

  // 大きさの変わるバイト列
  class Bytes {
    constructor(data = new Uint8Array()) { this.space = data; this.length = data.length; }
    get view() { return this.space.subarray(0, this.length); }
    resize(length) {
      if (length > this.space.length) {
        const space = new Uint8Array(Math.max(length, this.space.length * 2, 1024));
        space.set(this.view);
        this.space = space;
      } else if (length < this.length) this.space.fill(0, length, this.length);
      this.length = length;
    }
    add(data) { const at = this.length; this.resize(at + data.length); this.space.set(data, at); }
  }

  class Host {
    constructor(stdin, outputLimit) {
      this.stdin = stdin; this.stdinAt = 0; this.outputLimit = outputLimit;
      this.out = { 1: new Bytes(), 2: new Bytes() };
    }
    imports(module) {
      const all = {};
      for (const { module: from, name, kind } of WebAssembly.Module.imports(module)) {
        const method = this[(from === "gc" ? "gc_" : "wasi_") + name];
        if (kind !== "function" || !method) throw new Error(`使えない取り込みです: ${from}.${name}`);
        (all[from] ??= {})[name] = (...args) => {
          try { return method.apply(this, args); } catch (error) { if (error instanceof Fault) return FAULT; throw error; }
        };
      }
      return all;
    }
    read(start, size) {
      start >>>= 0; size >>>= 0;
      if (start + size > this.memory.buffer.byteLength) throw new Fault();
      return new Uint8Array(this.memory.buffer, start, size);
    }
    write(start, data) { this.read(start, data.length).set(data); }
    put(start, ...values) {
      const size = values.reduce((sum, one) => sum + one[1], 0);
      const at = new DataView(this.memory.buffer, this.read(start, size).byteOffset, size);
      let offset = 0;
      for (const [value, bytes] of values) {
        bytes === 8 ? at.setBigUint64(offset, BigInt.asUintN(64, BigInt(value)), true) : at.setUint32(offset, value, true);
        offset += bytes;
      }
    }
    vectors(start, count) {
      if (count >>> 0 > MAX_VECTORS) throw new Fault();
      const raw = this.read(start, count * 8), at = new DataView(raw.buffer, raw.byteOffset, raw.length);
      return Array.from({ length: raw.length / 8 }, (_, i) => [at.getUint32(i * 8, true), at.getUint32(i * 8 + 4, true)]);
    }
    scatter(vectors, data) {
      let at = 0;
      for (const [start, size] of vectors) {
        if (at >= data.length) break;
        this.write(start, data.subarray(at, at + size));
        at += size;
      }
      return Math.min(at, data.length);
    }
    print(fd, data) {
      this.out[fd].add(data);
      if (this.out[1].length + this.out[2].length > this.outputLimit) throw new Stop("output");
    }
    wasi_proc_exit(code) { throw new Stop("exit", code >>> 0); }
    wasi_args_sizes_get(a, b) { this.put(a, [0, 4]); this.put(b, [0, 4]); return OK; }
    wasi_environ_sizes_get(a, b) { this.put(a, [0, 4]); this.put(b, [0, 4]); return OK; }
    wasi_args_get() { return OK; }
    wasi_environ_get() { return OK; }
    wasi_clock_time_get(_clock, _precision, at) { this.put(at, [0, 8]); return OK; }
  }

  class ProgramHost extends Host {
    constructor(stdin, outputLimit) { super(stdin, outputLimit); this.report = null; this.leak = null; this.result = new Bytes(); this.done = false; }
    wasi_fd_write(fd, vectors, count, written) {
      if (fd !== 1 && fd !== 2) return BADF;
      let total = 0;
      for (const [start, size] of this.vectors(vectors, count)) { this.print(fd, this.read(start, size)); total += size; }
      this.put(written, [total, 4]);
      return OK;
    }
    wasi_fd_read(fd, vectors, count, done) {
      if (fd !== 0) return BADF;
      const list = this.vectors(vectors, count), size = list.reduce((sum, one) => sum + one[1], 0);
      const data = this.stdin.subarray(this.stdinAt, this.stdinAt + size);
      this.stdinAt += data.length;
      this.put(done, [this.scatter(list, data), 4]);
      return OK;
    }
    wasi_fd_fdstat_get(fd, at) {
      if (fd < 0 || fd > 2) return BADF;
      this.put(at, [CHARACTER, 8], [fd === 0 ? 2 : 64, 8], [0, 8]);
      return OK;
    }
    wasi_fd_close() { return OK; }
    wasi_fd_seek() { return SPIPE; }
    wasi_fd_prestat_get() { return BADF; }
    wasi_fd_prestat_dir_name() { return BADF; }
    wasi_fd_fdstat_set_flags() { return BADF; }
    wasi_path_open() { return NOTCAPABLE; }
    gc_report(name, size, line, column) {
      this.report ??= { kind: decode(this.read(name, Math.min(size >>> 0, 40))), line, column };
    }
    gc_leak(blocks, bytes) { this.leak = { blocks: blocks >>> 0, bytes: bytes >>> 0 }; }
    gc_result(start, size) {
      this.result.add(this.read(start, size));
      if (this.result.length > this.outputLimit) throw new Stop("output");
    }
    gc_done() { this.done = true; }
  }

  // コンパイラ用。メモリ上の作業場所（合計の大きさに上限つき）と、読み取り専用のヘッダーだけが見える
  class ToolHost extends Host {
    constructor(argv, files, library, outputLimit, diskLimit) {
      super(new Uint8Array(), outputLimit);
      this.argv = argv.map((one) => encode(one + "\0"));
      this.files = files; this.library = library; this.diskLimit = diskLimit;
      this.folders = new Set(["/", "/usr"]);
      for (const name of library.keys()) for (let i = name.indexOf("/", 1); i > 0; i = name.indexOf("/", i + 1)) this.folders.add(name.slice(0, i));
      this.fds = new Map([[3, { path: "/", data: null }]]);
      this.random = 0;
    }
    print(fd, data) {
      const room = this.outputLimit - this.out[1].length - this.out[2].length;
      if (room > 0) this.out[fd].add(data.subarray(0, room));
    }
    path(fd, start, size) {
      const base = this.fds.get(fd);
      if (!base || base.data) throw new Fault();
      const parts = [];
      for (const one of (base.path + "/" + decode(this.read(start, size))).split("/")) {
        if (one === "..") parts.pop();
        else if (one !== "" && one !== ".") parts.push(one);
      }
      return "/" + parts.join("/");
    }
    data(path) { return this.files.get(path) ?? this.library.get(path) ?? null; }
    room(extra) {
      let used = extra;
      for (const one of this.files.values()) used += one.length;
      if (extra > 0 && used > this.diskLimit) throw new Stop("disk");
    }
    wasi_args_sizes_get(count, size) {
      this.put(count, [this.argv.length, 4]);
      this.put(size, [this.argv.reduce((sum, one) => sum + one.length, 0), 4]);
      return OK;
    }
    wasi_args_get(table, at) {
      this.argv.forEach((one, index) => { this.put(table + 4 * index, [at, 4]); this.write(at, one); at += one.length; });
      return OK;
    }
    wasi_random_get(start, size) {
      const data = new Uint8Array(size >>> 0);
      for (let i = 0; i < data.length; i++) {
        this.random = Number((BigInt(this.random) * 1103515245n + 12345n) & 0x7FFFFFFFn);
        data[i] = this.random >> 16 & 255;
      }
      this.write(start, data);
      return OK;
    }
    wasi_fd_prestat_get(fd, at) { if (fd !== 3) return BADF; this.put(at, [0, 4], [1, 4]); return OK; }
    wasi_fd_prestat_dir_name(fd, start) { if (fd !== 3) return BADF; this.write(start, encode("/")); return OK; }
    wasi_fd_fdstat_get(fd, at) {
      const one = this.fds.get(fd);
      if (!one && !(fd >= 0 && fd <= 2)) return BADF;
      const rights = one ? 2 ** 30 - 1 : 64;
      this.put(at, [one ? one.data ? REGULAR : DIRECTORY : CHARACTER, 8], [rights, 8], [rights, 8]);
      return OK;
    }
    stat(at, path, data) {
      let number = 1n;
      for (const char of path) number = (number * 31n + BigInt(char.codePointAt(0))) & 0xFFFFFFFFFFFFn;
      this.put(at, [1, 8], [number, 8], [path === "" ? CHARACTER : data ? REGULAR : DIRECTORY, 8], [1, 8], [data?.length ?? 0, 8], [0, 8], [0, 8], [0, 8]);
      return OK;
    }
    wasi_fd_filestat_get(fd, at) {
      if (fd >= 0 && fd <= 2) return this.stat(at, "", null);
      const one = this.fds.get(fd);
      return one ? this.stat(at, one.path, one.data) : BADF;
    }
    wasi_path_filestat_get(fd, _flags, start, size, at) {
      const path = this.path(fd, start, size);
      if (this.folders.has(path)) return this.stat(at, path, null);
      const data = this.data(path);
      return data ? this.stat(at, path, data) : NOENT;
    }
    wasi_path_open(fd, _dirflags, start, size, flags, rights, _inheriting, fdflags, at) {
      const path = this.path(fd, start, size), number = Math.max(...this.fds.keys()) + 1;
      let one;
      if (this.folders.has(path)) one = { path, data: null };
      else {
        let data = this.data(path);
        const writable = (rights & 64n) !== 0n;
        if (data && flags & 4) return EXIST;
        if (flags & 2) return data ? NOTDIR : NOENT;
        if (!data || flags & 8 || (writable && !this.files.has(path))) {
          if (this.library.has(path) || path.lastIndexOf("/") !== 0) return !data && !(flags & 1) ? NOENT : PERM;
          if (!data && !(flags & 1)) return NOENT;
          this.files.set(path, data = new Bytes());
        }
        one = { path, data, at: fdflags & 1 ? data.length : 0, writable };
      }
      if (number > 200) return NOTCAPABLE;
      this.fds.set(number, one);
      this.put(at, [number, 4]);
      return OK;
    }
    wasi_fd_close(fd) { if (fd > 3) this.fds.delete(fd); return OK; }
    readAt(one, at, vectors, count, done) {
      const list = this.vectors(vectors, count), size = list.reduce((sum, item) => sum + item[1], 0);
      const data = one.data.view.subarray(at, at + size);
      this.put(done, [this.scatter(list, data), 4]);
      return data.length;
    }
    wasi_fd_read(fd, vectors, count, done) {
      if (fd === 0) { this.put(done, [0, 4]); return OK; }
      const one = this.fds.get(fd);
      if (!one) return BADF;
      if (!one.data) return ISDIR;
      one.at += this.readAt(one, one.at, vectors, count, done);
      return OK;
    }
    wasi_fd_pread(fd, vectors, count, at, done) {
      const one = this.fds.get(fd);
      if (!one?.data) return BADF;
      this.readAt(one, Number(at), vectors, count, done);
      return OK;
    }
    wasi_fd_write(fd, vectors, count, written) {
      const one = this.fds.get(fd);
      if (fd !== 1 && fd !== 2 && !one?.writable) return BADF;
      let total = 0;
      for (const [start, size] of this.vectors(vectors, count)) {
        const data = this.read(start, size);
        if (!one) this.print(fd, data);
        else {
          this.room(one.at + size - one.data.length);
          if (one.at + size > one.data.length) one.data.resize(one.at + size);
          one.data.space.set(data, one.at);
          one.at += size;
        }
        total += size;
      }
      this.put(written, [total, 4]);
      return OK;
    }
    wasi_fd_seek(fd, offset, whence, at) {
      const one = this.fds.get(fd);
      if (!one) return fd >= 0 && fd <= 2 ? SPIPE : BADF;
      if (!one.data || whence < 0 || whence > 2) return INVAL;
      const to = Number(offset) + [0, one.at, one.data.length][whence];
      if (to < 0) return INVAL;
      one.at = to;
      this.put(at, [to, 8]);
      return OK;
    }
    wasi_fd_filestat_set_size(fd, size) {
      const one = this.fds.get(fd);
      if (!one?.writable) return BADF;
      this.room(Number(size) - one.data.length);
      one.data.resize(Number(size));
      return OK;
    }
    wasi_fd_filestat_set_times() { return OK; }
    wasi_fd_readdir(_fd, _at, _size, _cookie, used) { this.put(used, [0, 4]); return OK; }
    wasi_path_create_directory() { return PERM; }
    wasi_path_remove_directory() { return PERM; }
    wasi_path_link() { return PERM; }
    wasi_path_symlink() { return PERM; }
    wasi_path_readlink() { return INVAL; }
    wasi_poll_oneoff() { return INVAL; }
    wasi_path_unlink_file(fd, start, size) { return this.files.delete(this.path(fd, start, size)) ? OK : NOENT; }
    wasi_path_rename(fd, start, size, toFd, toStart, toSize) {
      const old = this.path(fd, start, size), to = this.path(toFd, toStart, toSize), data = this.files.get(old);
      if (!data) return NOENT;
      if (to.lastIndexOf("/") !== 0 || this.library.has(to) || this.folders.has(to)) return PERM;
      this.files.delete(old);
      this.files.set(to, data);
      return OK;
    }
  }

  // 止まった理由の文はブラウザーごとに違う（Chrome・Edge、Firefox、Safari）
  const TRAPS = [
    [/unreachable/i, "unreachable"],
    [/call_indirect|indirect call|table|null function|signature/i, "function"],
    [/divi(de|sion) by zero|integer overflow|unrepresentable|invalid conversion|truncat|divide result/i, "number"],
    [/out of bounds/i, "memory"],
  ];

  function call(action) {
    try {
      action();
      return { exit: 0 };
    } catch (error) {
      if (error instanceof Stop) return error.reason === "exit" ? { exit: error.code } : { trap: error.reason };
      if (error instanceof RangeError || /recursion/i.test(error.message)) return { trap: "stack", frames: places(error) };
      if (!(error instanceof WebAssembly.RuntimeError)) return { trap: "other", frames: [], why: String(error).slice(0, 300) };
      return { trap: TRAPS.find(([pattern]) => pattern.test(error.message))?.[1] ?? "other", frames: places(error), why: error.message };
    }
  }
  const places = (error) => [...String(error.stack).matchAll(/wasm-function\[\d+\]:(0x[0-9a-f]+)/g)].slice(0, 16).map((one) => Number(one[1]));

  function start(module, host) {
    const { exports } = new WebAssembly.Instance(module, host.imports(module));
    host.memory = exports.memory;
    return exports;
  }

  let compiler, library;

  async function unpack(name) {
    const response = await fetch("c/" + name);
    if (!response.ok) throw new Error(`C の部品を読めません（${response.status}）`);
    return new Response(response.body.pipeThrough(new DecompressionStream("gzip")));
  }

  async function prepare(role) {
    if (role !== "tool") return;
    const [wasm, files] = await Promise.all([unpack("llvm.wasm.gz").then((one) => one.arrayBuffer()), unpack("library.json.gz").then((one) => one.json())]);
    library = new Map(Object.entries(files).map(([name, data]) => ["/" + name, new Bytes(fromBase64(data))]));
    compiler = await WebAssembly.compile(wasm);
  }

  const functions = {
    tool({ files, steps, keep, limits }) {
      const work = new Map(Object.entries(files).map(([name, data]) => ["/" + name, new Bytes(fromBase64(data))])), done = [];
      for (const argv of steps) {
        const host = new ToolHost(argv, work, library, limits.output, limits.disk);
        const exports = start(compiler, host);
        const result = call(() => exports._start());
        done.push({ exit: null, trap: null, ...result, text: decode(host.out[1].view) + decode(host.out[2].view) });
        if (result.exit !== 0) break;
      }
      return { steps: done, files: Object.fromEntries(keep.filter((name) => work.has("/" + name)).map((name) => [name, toBase64(work.get("/" + name).view)])) };
    },
    async program({ wasm, stdin, limits }) {
      const host = new ProgramHost(encode(stdin), limits.output);
      const exports = start(await WebAssembly.compile(fromBase64(wasm)), host);
      const result = { exit: null, trap: null, frames: [], ...call(() => exports._start()) };
      if (result.trap === "memory" && exports.__stack_pointer.value < 0) result.trap = "stack";
      if (result.trap !== null && result.trap !== "output") call(() => exports.__gc_flush());
      return { ...result, stdout: decode(host.out[1].view), stderr: decode(host.out[2].view), report: host.report, leak: host.leak,
        result: decode(host.result.view), done: host.done };
    },
  };

  self.onmessage = async ({ data }) => {
    try {
      if (data.start) {
        await prepare(data.start);
        self.postMessage({ ready: true });
      } else self.postMessage({ id: data.id, value: await functions[data.call](...data.args) });
    } catch (error) {
      self.postMessage({ id: data.id, error: String(error).slice(-2000) });
    }
  };
})();
