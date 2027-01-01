"""wasm ファイルの中身を、動かす前に調べる。決めた物だけを使っていることを確かめ、違えば動かさない。"""

MAX_PAGES = 1024  # 64 MB
MAX_TABLE = 10_000
KINDS = ("func", "table", "memory", "global", "tag")
WASI = "wasi_snapshot_preview1"
# プレイヤーのプログラムに渡す口。ファイル・通信・別プログラムの口はない
RUN_IMPORTS = {(WASI, name) for name in (
    "args_get", "args_sizes_get", "environ_get", "environ_sizes_get", "clock_time_get", "fd_close", "fd_fdstat_get",
    "fd_fdstat_set_flags", "fd_prestat_get", "fd_prestat_dir_name", "fd_read", "fd_seek", "fd_write", "path_open", "proc_exit")
} | {("gc", "report"), ("gc", "leak")}
TEST_IMPORTS = {("gc", "result"), ("gc", "done")}
RUN_EXPORTS = {"memory", "_start", "__gc_flush", "__stack_pointer"}


class BadWasm(Exception):
    pass


class _Reader:
    def __init__(self, data: bytes, pos: int = 0):
        self.data, self.pos = data, pos

    def take(self, size: int) -> bytes:
        if size < 0 or self.pos + size > len(self.data):
            raise BadWasm("途中で終わっています")
        self.pos += size
        return self.data[self.pos - size:self.pos]

    def byte(self) -> int:
        return self.take(1)[0]

    def num(self) -> int:
        value = shift = 0
        while True:
            one = self.byte()
            value |= (one & 127) << shift
            if one < 128:
                return value
            shift += 7
            if shift > 63:
                raise BadWasm("数が長すぎます")

    def name(self) -> str:
        return self.take(self.num()).decode("utf-8", "replace")

    def limits(self) -> dict:
        flags, low = self.byte(), self.num()
        return {"flags": flags, "min": low, "max": self.num() if flags & 1 else None}


def parse(data: bytes) -> dict:
    """{"imports", "exports", "memories", "tables", "start", "code"}。code は命令の並びが始まる位置。"""
    if data[:8] != b"\0asm\1\0\0\0":
        raise BadWasm("wasm ではありません")
    found = {"imports": [], "exports": [], "memories": [], "tables": [], "start": False, "code": 0}
    top = _Reader(data, 8)
    while top.pos < len(data):
        kind, size = top.byte(), top.num()
        begin = top.pos
        part = _Reader(top.take(size))
        if kind == 10:
            found["code"] = begin
        elif kind == 8:
            found["start"] = True
        elif kind not in (2, 4, 5, 7):
            continue
        else:
            for _ in range(part.num()):
                if kind == 2:
                    module, name, what = part.name(), part.name(), part.byte()
                    if what == 0:
                        part.num()
                    elif what == 1:
                        part.byte()
                        part.limits()
                    elif what == 2:
                        part.limits()
                    elif what == 3:
                        part.take(2)
                    elif what == 4:
                        part.byte()
                        part.num()
                    else:
                        raise BadWasm("知らない種類の取り込みがあります")
                    found["imports"].append((module, name, KINDS[what]))
                elif kind == 4:
                    part.byte()
                    found["tables"].append(part.limits())
                elif kind == 5:
                    found["memories"].append(part.limits())
                else:
                    found["exports"].append(part.name())
                    part.byte()
                    part.num()
    return found


def check_object(data: bytes) -> None:
    """プレイヤーの main.o。採点や見張りのための口を、直接使おうとしていないか。"""
    for module, name, _kind in parse(data)["imports"]:
        if module != "env" or name.startswith(("__gc_", "__wrap_", "__real_")):
            raise BadWasm(f"使えない取り込みです: {module}.{name}")


def check_program(data: bytes, testing: bool) -> dict:
    """リンクが終わったプログラム。"""
    found = parse(data)
    allowed = RUN_IMPORTS | TEST_IMPORTS if testing else RUN_IMPORTS
    for module, name, kind in found["imports"]:
        if kind != "func" or (module, name) not in allowed:
            raise BadWasm(f"使えない取り込みです: {module}.{name}")
    extra = set(found["exports"]) - RUN_EXPORTS
    if extra:
        raise BadWasm(f"使えない外向きの名前です: {sorted(extra)[0]}")
    if found["start"]:
        raise BadWasm("読み込んだだけで動き出します")
    if len(found["memories"]) != 1 or found["memories"][0]["flags"] != 1 or found["memories"][0]["max"] > MAX_PAGES:
        raise BadWasm("メモリの上限が正しくありません")
    if len(found["tables"]) > 1 or any(t["flags"] != 1 or t["max"] > MAX_TABLE for t in found["tables"]):
        raise BadWasm("関数の表が正しくありません")
    return found
