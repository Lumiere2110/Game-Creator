"""隔離の中のプログラムに渡す口（WASI）。本物のファイルは一切開かない。

- ProgramHost：プレイヤーのプログラム用。標準入力・標準出力・標準エラーと、検査の結果の出口だけ。
- ToolHost：コンパイラ用。メモリ上の作業場所（合計の大きさに上限つき）と、読み取り専用のヘッダーだけ。

口の中身を変えるときは、ブラウザー用の runners/browser/c_worker.js も同じにする。
"""

OK, BADF, EXIST, FAULT, INVAL, ISDIR, NOENT, NOTDIR, NOTEMPTY, PERM, SPIPE, NOTCAPABLE = 0, 8, 20, 21, 28, 31, 44, 54, 55, 63, 70, 76
DIRECTORY, REGULAR, CHARACTER = 3, 4, 2
MAX_VECTORS = 1024  # 一度に渡せる場所の数。多すぎる指定で、外側のメモリを使い切らせない


class Stop(Exception):
    """プログラムを終わらせる。reason は exit・output・disk のどれか。"""

    def __init__(self, reason: str, code: int | None = None):
        super().__init__(reason)
        self.reason, self.code = reason, code


class _Fault(Exception):
    pass


class Host:
    def __init__(self, stdin: bytes, output_limit: int):
        self.stdin, self.stdin_at, self.output_limit = stdin, 0, output_limit
        self.out = {1: bytearray(), 2: bytearray()}

    def function(self, module: str, name: str):
        """取り込む口に対応する関数。なければ None。"""
        method = getattr(self, ("gc_" if module == "gc" else "wasi_") + name, None)
        if method is None:
            return None

        def call(caller, *args):
            self.caller, self.memory = caller, caller.get("memory")
            try:
                return method(*args)
            except _Fault:
                return FAULT
        return call

    def read(self, start: int, size: int) -> bytes:
        start, size = start & 0xFFFFFFFF, size & 0xFFFFFFFF
        if start + size > self.memory.data_len(self.caller):
            raise _Fault
        return bytes(self.memory.read(self.caller, start, start + size))

    def write(self, start: int, data: bytes) -> None:
        start &= 0xFFFFFFFF
        if start + len(data) > self.memory.data_len(self.caller):
            raise _Fault
        if data:
            self.memory.write(self.caller, bytearray(data), start)

    def put(self, start: int, *values: tuple) -> None:
        """(値, バイト数) を順に書く。"""
        self.write(start, b"".join((value & (1 << 8 * size) - 1).to_bytes(size, "little") for value, size in values))

    def vectors(self, start: int, count: int) -> list:
        if not 0 <= count <= MAX_VECTORS:
            raise _Fault
        raw = self.read(start, count * 8)
        return [(int.from_bytes(raw[i:i + 4], "little"), int.from_bytes(raw[i + 4:i + 8], "little")) for i in range(0, len(raw), 8)]

    def scatter(self, vectors: list, data: bytes) -> int:
        at = 0
        for start, size in vectors:
            if at >= len(data):
                break
            self.write(start, data[at:at + size])
            at += size
        return min(at, len(data))

    def print(self, fd: int, data: bytes) -> None:
        self.out[fd] += data
        if len(self.out[1]) + len(self.out[2]) > self.output_limit:
            raise Stop("output")

    def wasi_proc_exit(self, code):
        raise Stop("exit", code & 0xFFFFFFFF)

    def _pair(self, a, b):
        self.put(a, (0, 4))
        self.put(b, (0, 4))
        return OK

    wasi_args_sizes_get = wasi_environ_sizes_get = _pair

    def wasi_args_get(self, *_):
        return OK

    wasi_environ_get = wasi_args_get

    def wasi_clock_time_get(self, _clock, _precision, at):  # 時計はいつも同じ。結果が毎回同じになる
        self.put(at, (0, 8))
        return OK

    def read_stdin(self, vectors: list) -> int:
        size = min(sum(size for _, size in vectors), len(self.stdin) - self.stdin_at)
        data = self.stdin[self.stdin_at:self.stdin_at + size]
        self.stdin_at += size
        return self.scatter(vectors, data)


class ProgramHost(Host):
    def __init__(self, stdin: bytes, output_limit: int):
        super().__init__(stdin, output_limit)
        self.report, self.leak, self.result, self.done = None, None, bytearray(), False

    def wasi_fd_write(self, fd, vectors, count, written):
        if fd not in self.out:
            return BADF
        total = 0
        for start, size in self.vectors(vectors, count):
            self.print(fd, self.read(start, size))
            total += size
        self.put(written, (total, 4))
        return OK

    def wasi_fd_read(self, fd, vectors, count, done):
        if fd != 0:
            return BADF
        self.put(done, (self.read_stdin(self.vectors(vectors, count)), 4))
        return OK

    def wasi_fd_fdstat_get(self, fd, at):
        if not 0 <= fd <= 2:
            return BADF
        self.put(at, (CHARACTER, 8), (2 if fd == 0 else 64, 8), (0, 8))  # 端末として見せる（1行ごとに出力される）
        return OK

    def wasi_fd_close(self, _fd):
        return OK

    def wasi_fd_seek(self, *_):
        return SPIPE

    def wasi_fd_prestat_get(self, *_):  # 開けるフォルダは1つもない
        return BADF

    wasi_fd_prestat_dir_name = wasi_fd_fdstat_set_flags = wasi_fd_prestat_get

    def wasi_path_open(self, *_):
        return NOTCAPABLE

    # 検査用のライブラリ（lib/gc_rt.c）からの知らせ
    def gc_report(self, name, size, line, column):
        if self.report is None:
            self.report = {"kind": self.read(name, min(size & 0xFFFFFFFF, 40)).decode("ascii", "replace"), "line": line, "column": column}

    def gc_leak(self, blocks, size):
        self.leak = {"blocks": blocks & 0xFFFFFFFF, "bytes": size & 0xFFFFFFFF}

    def gc_result(self, start, size):
        self.result += self.read(start, size)
        if len(self.result) > self.output_limit:
            raise Stop("output")

    def gc_done(self):
        self.done = True


class _Open:
    def __init__(self, path: str, data=None, at: int = 0, writable: bool = False):
        self.path, self.data, self.at, self.writable = path, data, at, writable


class ToolHost(Host):
    """library は「/usr/… の名前 → 中身を返す関数」。files は作業場所の最初のファイル。"""

    def __init__(self, argv: list, files: dict, library: dict, output_limit: int, disk_limit: int):
        super().__init__(b"", output_limit)
        self.argv = [one.encode("utf-8") + b"\0" for one in argv]
        self.files, self.library, self.disk_limit = files, library, disk_limit
        self.folders = {"/", "/usr"} | {name[:i] for name in library for i, c in enumerate(name) if c == "/" and i}
        self.fds = {3: _Open("/")}
        self.random = 0

    def print(self, fd: int, data: bytes) -> None:  # 長すぎるエラー文は、後ろを捨てて続ける
        room = self.output_limit - len(self.out[1]) - len(self.out[2])
        self.out[fd] += data[:max(0, room)]

    def _path(self, fd: int, start: int, size: int) -> str:
        base = self.fds.get(fd)
        if base is None or base.data is not None:
            raise _Fault
        parts = []
        for one in (base.path + "/" + self.read(start, size).decode("utf-8", "replace")).split("/"):
            if one == "..":
                parts[-1:] = []
            elif one not in ("", "."):
                parts.append(one)
        return "/" + "/".join(parts)

    def _data(self, path: str):
        if path in self.files:
            return self.files[path]
        if path in self.library:
            return self.library[path]()
        return None

    def _room(self, extra: int) -> None:
        if extra > 0 and sum(map(len, self.files.values())) + extra > self.disk_limit:
            raise Stop("disk")

    def wasi_args_sizes_get(self, count, size):
        self.put(count, (len(self.argv), 4))
        self.put(size, (sum(map(len, self.argv)), 4))
        return OK

    def wasi_args_get(self, table, at):
        for index, one in enumerate(self.argv):
            self.put(table + 4 * index, (at, 4))
            self.write(at, one)
            at += len(one)
        return OK

    def wasi_random_get(self, start, size):  # 一時ファイルの名前に使われるだけなので、毎回同じ並びでよい
        data = bytearray()
        while len(data) < size:
            self.random = (self.random * 1103515245 + 12345) & 0x7FFFFFFF
            data.append(self.random >> 16 & 255)
        self.write(start, bytes(data))
        return OK

    def wasi_fd_prestat_get(self, fd, at):
        if fd != 3:
            return BADF
        self.put(at, (0, 4), (1, 4))
        return OK

    def wasi_fd_prestat_dir_name(self, fd, start, _size):
        if fd != 3:
            return BADF
        self.write(start, b"/")
        return OK

    def wasi_fd_fdstat_get(self, fd, at):
        one = self.fds.get(fd)
        if one is None and not 0 <= fd <= 2:
            return BADF
        kind = CHARACTER if one is None else DIRECTORY if one.data is None else REGULAR
        rights = 64 if one is None else (1 << 30) - 1
        self.put(at, (kind, 8), (rights, 8), (rights, 8))
        return OK

    def _stat(self, at: int, path: str, data) -> int:
        kind = CHARACTER if path == "" else DIRECTORY if data is None else REGULAR
        number = 1
        for char in path:  # 同じファイルかどうかを、番号で見分けられる
            number = (number * 31 + ord(char)) & 0xFFFFFFFFFFFF
        self.put(at, (1, 8), (number, 8), (kind, 8), (1, 8), (len(data or b""), 8), (0, 8), (0, 8), (0, 8))
        return OK

    def wasi_fd_filestat_get(self, fd, at):
        if 0 <= fd <= 2:
            return self._stat(at, "", b"")
        one = self.fds.get(fd)
        return BADF if one is None else self._stat(at, one.path, one.data)

    def wasi_path_filestat_get(self, fd, _flags, start, size, at):
        path = self._path(fd, start, size)
        if path in self.folders:
            return self._stat(at, path, None)
        data = self._data(path)
        return NOENT if data is None else self._stat(at, path, data)

    def wasi_path_open(self, fd, _dirflags, start, size, flags, rights, _inheriting, fdflags, at):
        path, number = self._path(fd, start, size), max(self.fds) + 1
        create, folder, exclusive, truncate = flags & 1, flags & 2, flags & 4, flags & 8
        if path in self.folders:
            one = _Open(path)
        else:
            data, writable = self._data(path), bool(rights & 64)
            if data is not None and exclusive:
                return EXIST
            if folder:
                return NOENT if data is None else NOTDIR
            if data is None or truncate or (writable and path not in self.files):
                if path in self.library or path.count("/") != 1:  # 書けるのは作業場所のすぐ下だけ
                    return NOENT if data is None and not create else PERM
                if data is None and not create:
                    return NOENT
                data = self.files[path] = bytearray()
            one = _Open(path, data, len(data) if fdflags & 1 else 0, writable)
        if number > 200:
            return NOTCAPABLE
        self.fds[number] = one
        self.put(at, (number, 4))
        return OK

    def wasi_fd_close(self, fd):
        if fd > 3:
            self.fds.pop(fd, None)
        return OK

    def _read(self, one: _Open, at: int, vectors: int, count: int, done: int) -> int:
        vectors = self.vectors(vectors, count)
        data = bytes(one.data[at:at + sum(size for _, size in vectors)])
        self.put(done, (self.scatter(vectors, data), 4))
        return len(data)

    def wasi_fd_read(self, fd, vectors, count, done):
        if fd == 0:
            self.put(done, (0, 4))
            return OK
        one = self.fds.get(fd)
        if one is None:
            return BADF
        if one.data is None:
            return ISDIR
        one.at += self._read(one, one.at, vectors, count, done)
        return OK

    def wasi_fd_pread(self, fd, vectors, count, at, done):
        one = self.fds.get(fd)
        if one is None or one.data is None:
            return BADF
        self._read(one, at, vectors, count, done)
        return OK

    def wasi_fd_write(self, fd, vectors, count, written):
        total = 0
        one = self.fds.get(fd)
        if fd not in self.out and (one is None or not one.writable):
            return BADF
        for start, size in self.vectors(vectors, count):
            if one is None:
                self.print(fd, self.read(start, size))
            else:
                self._room(one.at + size - len(one.data))
                if one.at > len(one.data):
                    one.data.extend(bytes(one.at - len(one.data)))
                one.data[one.at:one.at + size] = self.read(start, size)
                one.at += size
            total += size
        self.put(written, (total, 4))
        return OK

    def wasi_fd_seek(self, fd, offset, whence, at):
        one = self.fds.get(fd)
        if one is None:
            return SPIPE if 0 <= fd <= 2 else BADF
        if one.data is None or whence not in (0, 1, 2):
            return INVAL
        to = offset + (0, one.at, len(one.data))[whence]
        if to < 0:
            return INVAL
        one.at = to
        self.put(at, (to, 8))
        return OK

    def wasi_fd_filestat_set_size(self, fd, size):
        one = self.fds.get(fd)
        if one is None or not one.writable:
            return BADF
        self._room(size - len(one.data))
        if size < len(one.data):
            del one.data[size:]
        else:
            one.data.extend(bytes(size - len(one.data)))
        return OK

    def wasi_fd_filestat_set_times(self, *_):
        return OK

    def wasi_fd_readdir(self, _fd, _at, _size, _cookie, used):  # 一覧は見せない（コンパイラは名前で探す）
        self.put(used, (0, 4))
        return OK

    def wasi_path_create_directory(self, *_):
        return PERM

    def wasi_path_remove_directory(self, *_):
        return PERM

    def wasi_path_link(self, *_):
        return PERM

    def wasi_path_symlink(self, *_):
        return PERM

    def wasi_path_readlink(self, *_):
        return INVAL

    def wasi_poll_oneoff(self, *_):
        return INVAL

    def wasi_path_unlink_file(self, fd, start, size):
        path = self._path(fd, start, size)
        return NOENT if self.files.pop(path, None) is None else OK

    def wasi_path_rename(self, fd, start, size, to_fd, to_start, to_size):
        old, new = self._path(fd, start, size), self._path(to_fd, to_start, to_size)
        if old not in self.files:
            return NOENT
        if new.count("/") != 1 or new in self.library or new in self.folders:
            return PERM
        self.files[new] = self.files.pop(old)
        return OK
