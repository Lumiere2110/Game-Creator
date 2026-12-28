"""プレイヤーのプログラムを1つ実行し、結果を JSON で標準出力に書く。

runner.py から別プロセスとして起動される。プログラムは標準入力から受け取る。

このプロセスの中で受け持つ制限（サンドボックス）：
- import できるモジュールを許可リストに限る
- ファイルの読み書き・フォルダの一覧を禁止する（Python 本体のフォルダの読み取りだけ許可）
- ネットワーク・サブプロセス・スレッド・ctypes などを禁止する

時間・メモリ・プロセス数・出力量の制限は外側の runner.py が OS の機能で受け持つ。

注意：sys.addaudithook は完全なセキュリティ境界ではない（docs/architecture.md 参照）。
入力：input() は依頼の stdin を1行ずつ読む（EchoInput）。

-I で起動されるため、このファイルは他のファイルを import できない。すべてここに書く。
"""

import ast
import builtins
import io
import math
import os
import sys
import time
import types

FILENAME = "main.py"
MAX_OUTPUT_CHARS = 100_000  # 結果として返す文字数
HARD_OUTPUT_CHARS = 1_000_000  # これを超えて出力したら実行を止める（終わらない print のループ対策）
SESSION_OUTPUT_CHARS = 4_000  # 常駐モードで 1 ティックに返す文字数
SESSION_HARD_OUTPUT_CHARS = 50_000  # 常駐モードで 1 ティックにこれを超えたら強制停止
MAX_ERROR_MESSAGE_CHARS = 4_000  # エラーメッセージの最大文字数（長大な __str__ 対策）
MAX_ERROR_NAME_CHARS = 200  # 例外名・関数名の最大文字数
MAX_TRACEBACK_FRAMES = 500  # 呼び出し履歴の最大フレーム数
SESSION_DEFAULT_ACTIONS = ("up", "down", "left", "right")

# プレイヤーが import できるモジュール（標準ライブラリのうち、外の世界に触れないもの）。
ALLOWED_MODULES = frozenset({
    "abc", "bisect", "collections", "copy", "dataclasses", "datetime", "decimal",
    "enum", "fractions", "functools", "heapq", "itertools", "json", "math",
    "operator", "random", "re", "statistics", "string", "textwrap", "time", "typing",
})
# 許可したモジュールが内部で後から読み込むもの。プレイヤーが直接 import してもよい安全なものに限る。
INTERNAL_MODULES = frozenset({"_strptime"})

# 名前がこれで始まる監査イベントはすべて禁止する。
DENIED_EVENT_PREFIXES = (
    "socket.", "subprocess.", "shutil.", "ctypes.", "winreg.", "msvcrt.", "mmap.",
    "os.system", "os.exec", "os.spawn", "os.posix_spawn", "os.fork", "os.forkpty",
    "os.startfile", "os.kill", "os.killpg", "os.remove", "os.rename", "os.rmdir",
    "os.mkdir", "os.chmod", "os.chown", "os.chflags", "os.chdir", "os.symlink",
    "os.link", "os.truncate", "os.utime", "os.putenv", "os.unsetenv",
    "os.add_dll_directory", "os.setxattr", "os.removexattr",
    "_thread.start_new_thread", "gc.get_objects", "gc.get_referrers", "gc.get_referents",
    "sys._current_frames", "sys.settrace", "sys.setprofile", "sys.monitoring.",
    "sys.addaudithook", "sys.remote_exec", "webbrowser.", "urllib.", "http.", "ftplib.", "smtplib.",
)

_WRITE_FLAGS = os.O_WRONLY | os.O_RDWR | os.O_CREAT | os.O_APPEND | os.O_TRUNC


class OutputLimitExceeded(BaseException):
    """出力が多すぎる。except Exception で受け止められないよう BaseException から作る。"""


def _make_capped_output_factory():
    """print() の出力を受け取るストリームを作る関数を返す。

    io.StringIO にため続けると、終わらない print のループでメモリを使い切ってしまうため。
    状態（parts / kept / total / keep / hard）と参照する型・関数・例外をクロージャに閉じ込め、
    呼び出しごとに __slots__ = () の新しいクラスを type() で生成することで、
    属性書き換え・builtins 書き換え・前ティックでの型メソッド書き換えによる回避を防ぐ。
    """
    limit_exc = OutputLimitExceeded
    _isinstance = isinstance
    _str = str
    _str_str = str.__str__
    _type = type
    _type_name_get = type.__dict__["__name__"].__get__
    _len = len
    _property = property
    _TypeError = TypeError
    _AttributeError = AttributeError
    _list_append = list.append
    _str_join = str.join

    def _get_encoding(self):
        return "utf-8"

    def _get_errors(self):
        return "strict"

    def _get_closed(self):
        return False

    def _ret_false(self):
        return False

    def _ret_true(self):
        return True

    def _flush(self):
        pass

    def _readonly_set(self, name, value):
        raise _AttributeError(f"'{_type_name_get(_type(self))}' object attribute '{name}' is read-only")

    def _readonly_del(self, name):
        raise _AttributeError(f"'{_type_name_get(_type(self))}' object attribute '{name}' is read-only")

    _prop_encoding = _property(_get_encoding)
    _prop_errors = _property(_get_errors)
    _prop_closed = _property(_get_closed)

    def create(keep: int = MAX_OUTPUT_CHARS, hard: int = HARD_OUTPUT_CHARS):
        parts = []
        kept = 0
        total = 0

        def write(self, text):
            nonlocal kept, total
            if not _isinstance(text, _str):
                raise _TypeError(f"write() argument must be str, not {_type_name_get(_type(text))}")
            s = text if _type(text) is _str else _str_str(text)
            n = _len(s)
            total += n
            if kept < keep:
                piece = s[: keep - kept]
                _list_append(parts, piece)
                kept += _len(piece)
            if total > hard:
                raise limit_exc()
            return n

        def writelines(self, lines):
            for line in lines:
                write(self, line)

        stream_cls = _type("CappedOutput", (), {
            "__slots__": (),
            "encoding": _prop_encoding,
            "errors": _prop_errors,
            "closed": _prop_closed,
            "isatty": _ret_false,
            "readable": _ret_false,
            "seekable": _ret_false,
            "writable": _ret_true,
            "flush": _flush,
            "write": write,
            "writelines": writelines,
            "__setattr__": _readonly_set,
            "__delattr__": _readonly_del,
        })

        def read() -> tuple[str, bool]:
            return _str_join("", parts), total > kept

        return stream_cls(), read

    return create


make_capped_output = _make_capped_output_factory()


def _make_json_encoder(ensure_ascii: bool = True, allow_nan: bool = False):
    """json モジュールに頼らず、クロージャに束縛した組み込み型だけで JSON 文字列へ符号化する関数を返す。

    プレイヤーによる json.JSONEncoder.iterencode や builtins 書き換えの影響を受けない。
    日本語・制御文字・サロゲート（非 BMP のサロゲートペアと孤立サロゲート）・NaN/Infinity・
    大きな整数・深い入れ子（反復処理）を安全に扱う。
    """
    _type = type
    _isinstance = isinstance
    _id = id
    _ord = ord
    _divmod = divmod
    _bool = bool
    _int = int
    _float = float
    _str = str
    _list = list
    _tuple = tuple
    _dict = dict
    _set = set
    _ValueError = ValueError
    _TypeError = TypeError
    _UnicodeEncodeError = UnicodeEncodeError

    _type_name_get = type.__dict__["__name__"].__get__
    _int_str = int.__str__
    _int_add = int.__add__
    _float_repr = float.__repr__
    _float_gt = float.__gt__
    _str_str = str.__str__
    _str_isascii = str.isascii
    _str_translate = str.translate
    _str_encode = str.encode
    _str_join = str.join
    _str_zfill = str.zfill
    _dict_items = dict.items
    _dict_get = dict.get
    _list_append = list.append
    _list_pop = list.pop
    _list_reverse = list.reverse
    _list_len = list.__len__
    _list_getitem = list.__getitem__
    _tuple_len = tuple.__len__
    _tuple_getitem = tuple.__getitem__
    _set_add = set.add
    _set_remove = set.remove
    _isnan = math.isnan
    _isinf = math.isinf

    _ascii_code_table = {c: f"\\u{c:04x}" for c in range(0x20)}
    _ascii_code_table.update({
        0x08: "\\b",
        0x09: "\\t",
        0x0A: "\\n",
        0x0C: "\\f",
        0x0D: "\\r",
        0x22: '\\"',
        0x5C: "\\\\",
    })
    if ensure_ascii:
        _ascii_code_table[0x7F] = "\\u007f"  # 標準の json と同じく DEL も符号化する
    _ascii_char_table = {chr(k): v for k, v in _ascii_code_table.items()}
    _hex4_fmt = "\\u%04x"
    _surrogate_fmt = "\\u%04x\\u%04x"
    _big_int_base = 10 ** 300
    _VAL = 0
    _RAW = 1
    _EXIT = 2

    def int_to_str(value: int) -> str:
        n = value if _type(value) is _int else _int_add(value, 0)
        try:
            return _int_str(n)
        except _ValueError:
            # sys.int_max_str_digits を超える巨大整数でも 300 桁（最小上限 640 未満）ずつ安全に文字列化する
            neg = n < 0
            if neg:
                n = -n
            chunks = []
            while n >= _big_int_base:
                n, rem = _divmod(n, _big_int_base)
                _list_append(chunks, _str_zfill(_int_str(rem), 300))
            _list_append(chunks, _int_str(n))
            _list_reverse(chunks)
            text = _str_join("", chunks)
            return "-" + text if neg else text

    def float_to_str(value: float) -> str:
        if _isnan(value):
            if allow_nan:
                return "NaN"
            raise _ValueError("Out of range float values are not JSON compliant: nan")
        if _isinf(value):
            if allow_nan:
                return "Infinity" if _float_gt(value, 0.0) else "-Infinity"
            raise _ValueError("Out of range float values are not JSON compliant: inf")
        return _float_repr(value)

    def encode_str(value: str) -> str:
        s = value if _type(value) is _str else _str_str(value)
        if _str_isascii(s):
            return '"' + _str_translate(s, _ascii_code_table) + '"'
        if not ensure_ascii:
            try:
                _str_encode(s, "utf-8")
            except _UnicodeEncodeError:
                out = ['"']
                for ch in s:
                    cp = _ord(ch)
                    if cp < 0x80:
                        esc = _dict_get(_ascii_char_table, ch)
                        _list_append(out, esc if esc is not None else ch)
                    elif 0xD800 <= cp <= 0xDFFF:
                        _list_append(out, _hex4_fmt % cp)
                    else:
                        _list_append(out, ch)
                _list_append(out, '"')
                return _str_join("", out)
            return '"' + _str_translate(s, _ascii_code_table) + '"'
        out = ['"']
        for ch in s:
            cp = _ord(ch)
            if cp < 0x80:
                esc = _dict_get(_ascii_char_table, ch)
                _list_append(out, esc if esc is not None else ch)
            elif cp <= 0xFFFF:
                _list_append(out, _hex4_fmt % cp)
            else:
                u = cp - 0x10000
                _list_append(out, _surrogate_fmt % (0xD800 | (u >> 10), 0xDC00 | (u & 0x3FF)))
        _list_append(out, '"')
        return _str_join("", out)

    def encode_key(key: object) -> str:
        kt = _type(key)
        if kt is _str:
            return encode_str(key)
        if key is None:
            return '"null"'
        if kt is _bool:
            return '"true"' if key else '"false"'
        if kt is _int or _isinstance(key, _int):
            return '"' + int_to_str(key) + '"'
        if kt is _float or _isinstance(key, _float):
            return '"' + float_to_str(key) + '"'
        if _isinstance(key, _str):
            return encode_str(key)
        raise _TypeError(f"keys must be str, int, float, bool or None, not {_type_name_get(kt)}")

    def encode(obj: object) -> str:
        out = []
        active = _set()
        stack = [(_VAL, obj)]
        while stack:
            op, val = _list_pop(stack)
            if op == _RAW:
                _list_append(out, val)
                continue
            if op == _EXIT:
                _set_remove(active, val)
                continue
            vt = _type(val)
            if val is None:
                _list_append(out, "null")
            elif vt is _bool:
                _list_append(out, "true" if val else "false")
            elif vt is _str:
                _list_append(out, encode_str(val))
            elif vt is _int:
                _list_append(out, int_to_str(val))
            elif vt is _float:
                _list_append(out, float_to_str(val))
            elif vt is _list or _isinstance(val, _list):
                n = _list_len(val)
                if n == 0:
                    _list_append(out, "[]")
                    continue
                cid = _id(val)
                if cid in active:
                    raise _ValueError("Circular reference detected")
                _set_add(active, cid)
                _list_append(out, "[")
                _list_append(stack, (_EXIT, cid))
                _list_append(stack, (_RAW, "]"))
                i = n - 1
                while i >= 0:
                    _list_append(stack, (_VAL, _list_getitem(val, i)))
                    if i > 0:
                        _list_append(stack, (_RAW, ","))
                    i -= 1
            elif vt is _tuple or _isinstance(val, _tuple):
                n = _tuple_len(val)
                if n == 0:
                    _list_append(out, "[]")
                    continue
                cid = _id(val)
                if cid in active:
                    raise _ValueError("Circular reference detected")
                _set_add(active, cid)
                _list_append(out, "[")
                _list_append(stack, (_EXIT, cid))
                _list_append(stack, (_RAW, "]"))
                i = n - 1
                while i >= 0:
                    _list_append(stack, (_VAL, _tuple_getitem(val, i)))
                    if i > 0:
                        _list_append(stack, (_RAW, ","))
                    i -= 1
            elif vt is _dict or _isinstance(val, _dict):
                items = _list(_dict_items(val))
                n = _list_len(items)
                if n == 0:
                    _list_append(out, "{}")
                    continue
                cid = _id(val)
                if cid in active:
                    raise _ValueError("Circular reference detected")
                _set_add(active, cid)
                _list_append(out, "{")
                _list_append(stack, (_EXIT, cid))
                _list_append(stack, (_RAW, "}"))
                i = n - 1
                while i >= 0:
                    k, v = _list_getitem(items, i)
                    encoded_k = encode_key(k)
                    _list_append(stack, (_VAL, v))
                    _list_append(stack, (_RAW, ":"))
                    _list_append(stack, (_RAW, encoded_k))
                    if i > 0:
                        _list_append(stack, (_RAW, ","))
                    i -= 1
            elif _isinstance(val, _str):
                _list_append(out, encode_str(val))
            elif _isinstance(val, _int):
                _list_append(out, int_to_str(val))
            elif _isinstance(val, _float):
                _list_append(out, float_to_str(val))
            else:
                raise _TypeError(f"Object of type {_type_name_get(vt)} is not JSON serializable")
        return _str_join("", out)

    return encode


def _make_json_decoder(allow_nan: bool = True):
    """json モジュールに頼らず、クロージャに束縛した組み込み型だけで JSON 文字列を復号する関数を返す。

    プレイヤーによる json.JSONDecoder.raw_decode や builtins 書き換えの影響を受けない。
    深い入れ子でも RecursionError にならないよう反復処理で復号する。
    """
    _type = type
    _isinstance = isinstance
    _int = int
    _float = float
    _str = str
    _chr = chr
    _ord = ord
    _len = len
    _min = min
    _ValueError = ValueError
    _TypeError = TypeError

    _str_str = str.__str__
    _str_find = str.find
    _str_join = str.join
    _list_append = list.append
    _list_pop = list.pop

    _ws_chars = frozenset(" \t\n\r")
    _hex_digits = frozenset("0123456789abcdefABCDEF")
    _digits = frozenset("0123456789")
    _simple_escapes = {
        '"': '"',
        "\\": "\\",
        "/": "/",
        "b": "\b",
        "f": "\f",
        "n": "\n",
        "r": "\r",
        "t": "\t",
    }
    _nan = float("nan")
    _inf = float("inf")
    _neg_inf = float("-inf")
    _big_int_chunk = 300
    _big_int_base = 10 ** 300
    _IN_LIST = 0
    _IN_DICT = 1

    def parse_hex4(s: str, pos: int, end: int) -> int:
        if pos + 4 > end:
            raise _ValueError("Invalid \\uXXXX escape")
        h0 = s[pos]
        h1 = s[pos + 1]
        h2 = s[pos + 2]
        h3 = s[pos + 3]
        if (h0 not in _hex_digits or h1 not in _hex_digits
                or h2 not in _hex_digits or h3 not in _hex_digits):
            raise _ValueError("Invalid \\uXXXX escape")
        return _int(s[pos : pos + 4], 16)

    def parse_string(s: str, pos: int, end: int) -> tuple[str, int]:
        parts = None
        while True:
            q = _str_find(s, '"', pos)
            if q == -1:
                raise _ValueError("Unterminated string")
            b = _str_find(s, "\\", pos, q)
            if b == -1:
                chunk = s[pos:q]
                if chunk and _ord(_min(chunk)) < 0x20:
                    raise _ValueError("Invalid control character in string")
                if parts is None:
                    return chunk, q + 1
                if chunk:
                    _list_append(parts, chunk)
                return _str_join("", parts), q + 1
            if parts is None:
                parts = []
            if b > pos:
                chunk = s[pos:b]
                if _ord(_min(chunk)) < 0x20:
                    raise _ValueError("Invalid control character in string")
                _list_append(parts, chunk)
            pos = b + 1
            if pos >= end:
                raise _ValueError("Unterminated string")
            esc = s[pos]
            pos += 1
            if esc in _simple_escapes:
                _list_append(parts, _simple_escapes[esc])
            elif esc == "u":
                code = parse_hex4(s, pos, end)
                pos += 4
                if 0xD800 <= code <= 0xDBFF and pos + 6 <= end and s[pos] == "\\" and s[pos + 1] == "u":
                    h0 = s[pos + 2]
                    h1 = s[pos + 3]
                    h2 = s[pos + 4]
                    h3 = s[pos + 5]
                    if (h0 in _hex_digits and h1 in _hex_digits
                            and h2 in _hex_digits and h3 in _hex_digits):
                        lo = _int(s[pos + 2 : pos + 6], 16)
                        if 0xDC00 <= lo <= 0xDFFF:
                            code = 0x10000 + ((code - 0xD800) << 10) + (lo - 0xDC00)
                            pos += 6
                _list_append(parts, _chr(code))
            else:
                raise _ValueError(f"Invalid \\escape: {esc!r}")

    def parse_int_token(token: str) -> int:
        try:
            return _int(token)
        except _ValueError:
            # sys.int_max_str_digits を超える巨大整数でも 300 桁ずつ安全に復号する
            neg = token[0] == "-"
            digits = token[1:] if neg else token
            n = _len(digits)
            acc = 0
            idx = 0
            while idx < n:
                nxt = idx + _big_int_chunk
                if nxt > n:
                    nxt = n
                piece = digits[idx:nxt]
                if nxt - idx == _big_int_chunk:
                    acc = acc * _big_int_base + _int(piece)
                else:
                    acc = acc * (10 ** (nxt - idx)) + _int(piece)
                idx = nxt
            return -acc if neg else acc

    def parse_number(s: str, pos: int, end: int) -> tuple[int | float, int]:
        start = pos
        if s[pos] == "-":
            pos += 1
            if pos >= end:
                raise _ValueError("Invalid number")
        ch = s[pos]
        if ch == "0":
            pos += 1
            if pos < end and s[pos] in _digits:
                raise _ValueError("Invalid number with leading zero")
        elif ch in _digits:
            pos += 1
            while pos < end and s[pos] in _digits:
                pos += 1
        else:
            raise _ValueError("Invalid number")
        is_float = False
        if pos < end and s[pos] == ".":
            is_float = True
            pos += 1
            if pos >= end or s[pos] not in _digits:
                raise _ValueError("Invalid fractional number")
            while pos < end and s[pos] in _digits:
                pos += 1
        if pos < end and (s[pos] == "e" or s[pos] == "E"):
            is_float = True
            pos += 1
            if pos < end and (s[pos] == "+" or s[pos] == "-"):
                pos += 1
            if pos >= end or s[pos] not in _digits:
                raise _ValueError("Invalid exponent in number")
            while pos < end and s[pos] in _digits:
                pos += 1
        token = s[start:pos]
        if is_float:
            return _float(token), pos
        return parse_int_token(token), pos

    def decode(text: str) -> object:
        if _type(text) is _str:
            s = text
        elif _isinstance(text, _str):
            s = _str_str(text)
        else:
            raise _TypeError("JSON input must be str")
        end = _len(s)
        pos = 0
        stack = []

        while True:
            while pos < end and s[pos] in _ws_chars:
                pos += 1
            if pos >= end:
                raise _ValueError("Unexpected end of JSON")
            ch = s[pos]
            if ch == "[":
                pos += 1
                while pos < end and s[pos] in _ws_chars:
                    pos += 1
                if pos < end and s[pos] == "]":
                    pos += 1
                    val = []
                else:
                    _list_append(stack, (_IN_LIST, []))
                    continue
            elif ch == "{":
                pos += 1
                while pos < end and s[pos] in _ws_chars:
                    pos += 1
                if pos < end and s[pos] == "}":
                    pos += 1
                    val = {}
                else:
                    if pos >= end or s[pos] != '"':
                        raise _ValueError("Expecting property name enclosed in double quotes")
                    key, pos = parse_string(s, pos + 1, end)
                    while pos < end and s[pos] in _ws_chars:
                        pos += 1
                    if pos >= end or s[pos] != ":":
                        raise _ValueError("Expecting ':' delimiter")
                    pos += 1
                    _list_append(stack, (_IN_DICT, {}, key))
                    continue
            elif ch == '"':
                val, pos = parse_string(s, pos + 1, end)
            elif ch == "t" and s[pos : pos + 4] == "true":
                val = True
                pos += 4
            elif ch == "f" and s[pos : pos + 5] == "false":
                val = False
                pos += 5
            elif ch == "n" and s[pos : pos + 4] == "null":
                val = None
                pos += 4
            elif allow_nan and ch == "N" and s[pos : pos + 3] == "NaN":
                val = _nan
                pos += 3
            elif allow_nan and ch == "I" and s[pos : pos + 8] == "Infinity":
                val = _inf
                pos += 8
            elif allow_nan and ch == "-" and s[pos : pos + 9] == "-Infinity":
                val = _neg_inf
                pos += 9
            elif ch == "-" or ch in _digits:
                val, pos = parse_number(s, pos, end)
            else:
                raise _ValueError(f"Unexpected character at position {pos}")

            while True:
                if not stack:
                    while pos < end and s[pos] in _ws_chars:
                        pos += 1
                    if pos != end:
                        raise _ValueError("Extra data")
                    return val
                top = stack[-1]
                if top[0] == _IN_LIST:
                    _list_append(top[1], val)
                    while pos < end and s[pos] in _ws_chars:
                        pos += 1
                    if pos >= end:
                        raise _ValueError("Unterminated array")
                    ch = s[pos]
                    if ch == ",":
                        pos += 1
                        break
                    if ch == "]":
                        pos += 1
                        val = _list_pop(stack)[1]
                        continue
                    raise _ValueError("Expecting ',' or ']' delimiter")
                else:
                    dct = top[1]
                    dct[top[2]] = val
                    while pos < end and s[pos] in _ws_chars:
                        pos += 1
                    if pos >= end:
                        raise _ValueError("Unterminated object")
                    ch = s[pos]
                    if ch == ",":
                        pos += 1
                        while pos < end and s[pos] in _ws_chars:
                            pos += 1
                        if pos >= end or s[pos] != '"':
                            raise _ValueError("Expecting property name enclosed in double quotes")
                        key, pos = parse_string(s, pos + 1, end)
                        while pos < end and s[pos] in _ws_chars:
                            pos += 1
                        if pos >= end or s[pos] != ":":
                            raise _ValueError("Expecting ':' delimiter")
                        pos += 1
                        stack[-1] = (_IN_DICT, dct, key)
                        break
                    if ch == "}":
                        pos += 1
                        val = _list_pop(stack)[1]
                        continue
                    raise _ValueError("Expecting ',' or '}' delimiter")

    return decode


class SandboxViolation(PermissionError):
    """ゲームのサンドボックスで禁止された操作。Python 自体のエラーではない。"""


class BlockedImport(ImportError):
    """許可リストにないモジュールの import。"""


class _BlockedFrame(ValueError):
    """sys._getframe の禁止。

    collections.namedtuple / typing / enum / dataclasses は内部で sys._getframe() を呼び、
    ValueError でフォールバックするため、ValueError のサブクラスにする。
    プレイヤーが直接呼んで捕捉しなかった場合は describe_error で SandboxError として扱う。
    """


def _python_roots() -> tuple:
    if sys.platform == "emscripten":
        # ブラウザ版（Pyodide）は sys.prefix が "/" なので、標準ライブラリのある /lib だけを読めるようにする。
        # 標準ライブラリは /lib/python3.13/ にも /lib/python313.zip にもなりうるので、その1つ上にする。
        roots = {os.path.normcase(os.path.realpath(os.path.dirname(os.path.dirname(os.__file__))))}
        return tuple(root.rstrip("\\/") + os.sep for root in roots)
    roots = {os.path.normcase(os.path.realpath(p)) for p in (sys.base_prefix, sys.base_exec_prefix)}
    return tuple(root.rstrip("\\/") + os.sep for root in roots)


def _make_safe_import():
    """許可リスト外のモジュールを sys.modules キャッシュ経由でも拒否する __import__ ラッパー。"""
    real_import = builtins.__import__
    allowed = ALLOWED_MODULES
    internal = INTERNAL_MODULES
    allowed_text = ", ".join(sorted(allowed))
    blocked_import_cls = BlockedImport
    _isinstance = isinstance
    _str = str
    _str_str = str.__str__
    _str_split = str.split
    _int = int
    _int_add = int.__add__
    _type = type
    _type_name_get = type.__dict__["__name__"].__get__
    _type_error = TypeError

    def safe_import(name, globals=None, locals=None, fromlist=(), level=0):
        if not _isinstance(name, _str):
            raise _type_error(f"__import__() argument 1 must be str, not {_type_name_get(_type(name))}")
        if not _isinstance(level, _int):
            raise _type_error(f"level must be int, not {_type_name_get(_type(level))}")
        raw_level = level if _type(level) is _int else _int_add(level, 0)
        if raw_level != 0:
            raise blocked_import_cls("このゲームでは相対インポートは使えません。")
        raw_name = name if _type(name) is _str else _str_str(name)
        top = _str_split(raw_name, ".", 1)[0]
        if top in allowed or raw_name in internal:
            return real_import(raw_name, globals, locals, fromlist, raw_level)
        raise blocked_import_cls(f"このゲームでは '{raw_name}' モジュールは使えません。"
                                 f"使えるモジュール: {allowed_text}")

    return safe_import


# ブラウザ版で sys.modules から外すモジュール。js などは監査フックを通らずにネットワークや画面に触れられ、
# worker（このファイル）は常駐セッションの応答の送り先に届いてしまう。
# 許可したモジュールが持つ sys（例：dataclasses.sys）から sys.modules を直接引けるので、import の禁止だけでは足りない。
HOST_MODULE_PREFIXES = ("js", "pyodide", "_pyodide", "emscripten", "micropip", "worker")


def _hide_host_modules() -> None:
    for name in list(sys.modules):
        top = name.split(".", 1)[0]
        if top in HOST_MODULE_PREFIXES or top.startswith(("pyodide", "_pyodide")):
            del sys.modules[name]


def preload_allowed_modules() -> None:
    """許可したモジュールを、サンドボックスを入れる前に読み込んでおく。

    ブラウザ版は Worker の起動のとき（時間を数える前）にも呼ぶ。Pyodide では C 拡張（_decimal など）の
    読み込みに時間がかかり、混んでいると実行の制限時間を食ってしまうため（パソコン版では一瞬で終わる）。
    """
    for name in ALLOWED_MODULES | INTERNAL_MODULES:
        __import__(name)
    # 許可モジュールが実行時に遅延 import する内部モジュールも先に読み込んでおく
    __import__("random").Random().seed("init")
    __import__("datetime").datetime.strptime("2026-01-01", "%Y-%m-%d")


def install_sandbox() -> None:
    """監査フックを入れる。一度入れると外せない。

    フックが参照する値・関数・例外クラスはすべてクロージャに束縛し、
    モジュールグローバルの書き換えで制限が無効化されないようにする。
    """
    preload_allowed_modules()
    if sys.platform == "emscripten":
        _hide_host_modules()

    roots = _python_roots()
    allowed = ALLOWED_MODULES
    internal = INTERNAL_MODULES
    allowed_text = ", ".join(sorted(allowed))
    denied_prefixes = DENIED_EVENT_PREFIXES
    write_flags = _WRITE_FLAGS
    blocked_import_cls = BlockedImport
    violation_cls = SandboxViolation
    blocked_frame_cls = _BlockedFrame
    fsdecode = os.fsdecode
    abspath = os.path.abspath
    normcase = os.path.normcase
    _isinstance = isinstance
    _type = type
    _bytes = bytes
    _str = str
    _str_str = str.__str__
    _str_split = str.split
    _str_startswith = str.startswith
    _int = int
    _int_add = int.__add__
    _tuple = tuple
    _any = any

    def is_under(path: object) -> bool:
        if _isinstance(path, _bytes):
            path = fsdecode(path)
        if not _isinstance(path, _str):  # ファイル記述子（数値）での open は許可しない
            return False
        raw_path = path if _type(path) is _str else _str_str(path)
        return _str_startswith(normcase(abspath(raw_path)), roots)

    def is_read_only(mode: object, flags: object) -> bool:
        if _isinstance(mode, _str):
            raw_mode = mode if _type(mode) is _str else _str_str(mode)
            return not _any(c in raw_mode for c in "wax+")
        if _isinstance(flags, _int):
            raw_flags = flags if _type(flags) is _int else _int_add(flags, 0)
            return (raw_flags & write_flags) == 0
        return False

    def hook(event: str, args: tuple) -> None:
        if event == "import":
            raw = args[0] if args else ""
            if raw is None:
                name = ""
            elif _type(raw) is _str:
                name = raw
            elif _isinstance(raw, _str):
                name = _str_str(raw)
            else:
                name = ""
            top = _str_split(name, ".", 1)[0]
            if top in allowed or name in internal:
                return
            raise blocked_import_cls(f"このゲームでは '{name}' モジュールは使えません。"
                                     f"使えるモジュール: {allowed_text}")
        if event == "open":
            path, mode, flags = (_tuple(args) + (None, None, None))[:3]
            if is_read_only(mode, flags) and is_under(path):
                return
            raise violation_cls("このゲームではファイルを開けません。")
        if event in ("os.listdir", "os.scandir"):
            path = args[0] if args else "."
            if is_under(path if path is not None else "."):
                return
            raise violation_cls("このゲームではフォルダの中身を見られません。")
        if event == "sys._getframe":
            raise blocked_frame_cls("このゲームでは使えない操作です（sys._getframe）。")
        if _str_startswith(event, denied_prefixes):
            raise violation_cls(f"このゲームでは使えない操作です（{event}）。")

    sys.addaudithook(hook)


def _make_describe_error(max_message_chars: int = MAX_ERROR_MESSAGE_CHARS):
    """例外を画面に出しやすい形の辞書にする関数を返す。

    組み込み関数・型・例外クラス・sys をクロージャに束縛し、
    traceback モジュールに依存せず C 属性からフレームをたどる。
    壊れた __str__ や長大なメッセージでも worker.py が落ちたり通信上限を超えたりしないよう保護する。
    """
    _type = type
    _isinstance = isinstance
    _str = str
    _str_str = str.__str__
    _int = int
    _int_add = int.__add__
    _int_bit_length = int.bit_length
    _bool = bool
    _len = len
    _sys = sys
    _BaseException = BaseException
    _SyntaxError = SyntaxError
    _MemoryError = MemoryError
    _OutputLimitExceeded = OutputLimitExceeded
    _sandbox_types = (SandboxViolation, BlockedImport, _BlockedFrame)
    _tb_type = types.TracebackType
    _exc_tb_get = BaseException.__traceback__.__get__
    _type_name_get = type.__dict__["__name__"].__get__
    _filename = FILENAME
    _list_append = list.append
    _max_msg = max_message_chars
    _max_name = MAX_ERROR_NAME_CHARS
    _max_frames = MAX_TRACEBACK_FRAMES
    _make_cap = make_capped_output
    _sink_hard = SESSION_HARD_OUTPUT_CHARS

    def safe_text(value: object, fallback: str) -> str:
        sink, _ = _make_cap(0, _sink_hard)
        prev_out, prev_err = _sys.stdout, _sys.stderr
        _sys.stdout = sink
        _sys.stderr = sink
        try:
            raw = value if _type(value) is _str else _str(value)
            text = raw if _type(raw) is _str else (_str_str(raw) if _isinstance(raw, _str) else fallback)
        except _BaseException:
            return fallback
        finally:
            _sys.stdout = prev_out
            _sys.stderr = prev_err
        if _len(text) > _max_msg:
            return text[:_max_msg] + "…（長すぎるため省略しました）"
        return text

    def safe_int_or_none(value: object) -> int | None:
        if value is None:
            return None
        if _type(value) is _int:
            return value if _int_bit_length(value) <= 64 else None
        if _isinstance(value, _int) and not _isinstance(value, _bool):
            val = _int_add(value, 0)
            return val if _int_bit_length(val) <= 64 else None
        return None

    def describe_error_bound(exc: BaseException) -> dict:
        try:
            raw_name = _type_name_get(_type(exc))
            name = (raw_name if _type(raw_name) is _str
                    else (_str_str(raw_name) if _isinstance(raw_name, _str) else "Error"))
        except _BaseException:
            name = "Error"
        if _len(name) > _max_name:
            name = name[:_max_name]

        info = {
            "kind": "runtime",
            "name": name,
            "message": "",
            "file": _filename,
            "line": None,
            "column": None,
            "traceback": [],
        }
        if _isinstance(exc, _SyntaxError):  # IndentationError と TabError も含む
            info["kind"] = "syntax"
            try:
                msg_val = exc.msg
            except _BaseException:
                msg_val = None
            if msg_val is None:
                info["message"] = ""
            else:
                info["message"] = safe_text(msg_val, f"<{name}（メッセージを表示できません）>")
            try:
                exc_file = exc.filename
            except _BaseException:
                exc_file = None
            if _type(exc_file) is _str and exc_file == _filename:
                try:
                    info["line"] = safe_int_or_none(exc.lineno)
                except _BaseException:
                    info["line"] = None
                try:
                    info["column"] = safe_int_or_none(exc.offset)
                except _BaseException:
                    info["column"] = None
            return info

        if _isinstance(exc, _sandbox_types):
            info["kind"] = "sandbox"
            info["name"] = "SandboxError"
            info["message"] = safe_text(exc, "このゲームでは使えない操作です。")
        elif _isinstance(exc, _OutputLimitExceeded):
            info["kind"] = "limit"
            info["name"] = "OutputLimit"
            info["message"] = "出力が多すぎるため実行を止めました。print() が終わらないループの中にないか確認してください。"
        elif _isinstance(exc, _MemoryError):
            info["kind"] = "limit"
            info["name"] = "MemoryLimit"
            info["message"] = "使えるメモリの上限を超えました。とても大きなリストや文字列を作っていないか確認してください。"
        else:
            info["message"] = safe_text(exc, f"<{name}（メッセージを表示できません）>")

        frames = []
        try:
            tb = _exc_tb_get(exc)
        except _BaseException:
            tb = None
        while tb is not None and _type(tb) is _tb_type:
            code_obj = tb.tb_frame.f_code
            if code_obj.co_filename == _filename:
                func_name = code_obj.co_name
                if _len(func_name) > _max_name:
                    func_name = func_name[:_max_name]
                _list_append(frames, {"line": tb.tb_lineno, "function": func_name})
            tb = tb.tb_next
        if _len(frames) > _max_frames:
            frames = frames[-_max_frames:]
        info["traceback"] = frames
        if frames:
            info["line"] = frames[-1]["line"]
        return info

    return describe_error_bound


describe_error = _make_describe_error()


def _grading_input(prompt: object = "") -> str:
    """採点用の input()。メッセージも入力した文字も出力に書かない（出力の比較に混ぜないため）。

    1行読んで末尾の改行を取る。入力が尽きたら本物の input() と同じ EOFError を出す。
    """
    line = sys.stdin.readline()
    if not line:
        raise EOFError("EOF when reading a line")
    return line[:-1] if line.endswith("\n") else line


def literal(text: str, what: str) -> object:
    """教材に書かれた Python のリテラル（数・文字列・タプル・リストなど）を値にする。"""
    try:
        return ast.literal_eval(text)
    except (ValueError, SyntaxError, TypeError, MemoryError, RecursionError) as exc:
        raise ValueError(f"教材の {what} を読めません: {text!r}") from exc


def make_values_equal():
    """2つの値が、タプル・リスト・辞書・集合の中身も含めて型と値が同じかを比べる関数を返す。

    循環参照や深い入れ子でも RecursionError で落ちないよう、明示的なスタックと訪問済みペアで反復比較する。
    監査フックと同様に、参照する組み込み関数・型・メソッドはすべてクロージャに束縛し、
    プレイヤーのコードによる builtins 等の書き換えで採点比較が無効化されないようにする。
    """
    _type = type
    _len = len
    _id = id
    _list = list
    _tuple = tuple
    _dict = dict
    _set = set
    _frozenset = frozenset
    _zip = zip
    _bool = bool
    _Exception = Exception
    _missing = object()
    _seq_types = (_list, _tuple)
    _set_types = (_set, _frozenset)
    _dict_items = dict.items
    _dict_pop = dict.pop
    _list_append = list.append
    _list_extend = list.extend
    _list_pop = list.pop
    _set_add = set.add

    def values_equal(actual: object, expected: object) -> bool:
        stack = [(actual, expected)]
        seen = _set()
        while stack:
            a, e = _list_pop(stack)
            ta = _type(a)
            if ta is not _type(e):
                return False
            if ta in _seq_types:
                pair = (_id(a), _id(e))
                if pair in seen:
                    continue
                _set_add(seen, pair)
                if _len(a) != _len(e):
                    return False
                _list_extend(stack, _zip(a, e))
            elif ta is _dict:
                pair = (_id(a), _id(e))
                if pair in seen:
                    continue
                _set_add(seen, pair)
                if _len(a) != _len(e):
                    return False
                expected_key_types = {_type(ek) for ek in e}
                expected_key_map = {ek: ek for ek in e}
                for ak, av in _list(_dict_items(a)):
                    if _type(ak) not in expected_key_types:
                        return False
                    try:
                        ek = _dict_pop(expected_key_map, ak, _missing)
                    except _Exception:
                        return False
                    if ek is _missing:
                        return False
                    _list_append(stack, (ak, ek))
                    _list_append(stack, (av, e[ek]))
            elif ta in _set_types:
                pair = (_id(a), _id(e))
                if pair in seen:
                    continue
                _set_add(seen, pair)
                if _len(a) != _len(e):
                    return False
                expected_elem_types = {_type(ee) for ee in e}
                expected_elem_map = {ee: ee for ee in e}
                for ae in _list(a):
                    if _type(ae) not in expected_elem_types:
                        return False
                    try:
                        ee = _dict_pop(expected_elem_map, ae, _missing)
                    except _Exception:
                        return False
                    if ee is _missing:
                        return False
                    _list_append(stack, (ae, ee))
            else:
                try:
                    same = _bool(a == e)
                except _Exception:
                    return False
                if not same:
                    return False
        return True

    return values_equal


values_equal = make_values_equal()


def _make_safe_repr():
    """返り値を表示用文字列にする関数を返す（深い入れ子や壊れた __repr__ でも落ちない）。"""
    _repr = repr
    _type = type
    _isinstance = isinstance
    _str = str
    _str_str = str.__str__
    _len = len
    _sys = sys
    _type_name_get = type.__dict__["__name__"].__get__
    _RecursionError = RecursionError
    _BaseException = BaseException
    _make_cap = make_capped_output
    _sink_hard = SESSION_HARD_OUTPUT_CHARS
    _max_name = MAX_ERROR_NAME_CHARS

    def safe_repr(value: object) -> str:
        try:
            raw_name = _type_name_get(_type(value))
            type_name = raw_name if _type(raw_name) is _str else "object"
        except _BaseException:
            type_name = "object"
        if _len(type_name) > _max_name:
            type_name = type_name[:_max_name]
        sink, _ = _make_cap(0, _sink_hard)
        prev_out, prev_err = _sys.stdout, _sys.stderr
        _sys.stdout = sink
        _sys.stderr = sink
        try:
            raw = _repr(value)
            text = raw if _type(raw) is _str else (_str_str(raw) if _isinstance(raw, _str) else "")
            return text[:2000]
        except _RecursionError:
            return f"<{type_name}（入れ子が深すぎるため省略）>"
        except _BaseException:
            return f"<{type_name}（表示できません）>"
        finally:
            _sys.stdout = prev_out
            _sys.stderr = prev_err

    return safe_repr


safe_repr = _make_safe_repr()


def _make_check_runner(checks: list):
    """採点用のチェックを事前解釈し、プレイヤーの関数・メソッドを呼んで採点する関数を返す。

    args / init_args / expect / expect_in の literal_eval と出力ストリームの作成は
    プレイヤーのコードを実行する前に済ませ、比較に使う組み込み関数・型・メソッドもすべて
    クロージャに束縛することで、プレイヤーによる builtins や ast・contextlib の書き換えで
    採点が壊れないようにする。
    """
    make_cap = make_capped_output
    parsed = []
    for check in checks:
        args_text = check.get("args", "").strip()
        args = literal(f"({args_text},)", "args") if args_text else ()
        # 書き換えを調べるときは、比べるための別のコピーを先に作っておく
        original_args = literal(f"({args_text},)", "args") if args_text and check.get("keep_args") else None
        if "expect_in" in check:
            raw_candidates = literal(check["expect_in"], "expect_in")
            if type(raw_candidates) not in (tuple, list, set, frozenset) or not raw_candidates:
                raise ValueError("教材の expect_in は1つ以上の候補（タプル・リスト・集合）にしてください")
            match_mode = "in"
            expected = tuple(raw_candidates)
        else:
            match_mode = "eq"
            expected = literal(check["expect"], "expect")
        if "class" in check:
            init_text = check.get("init_args", "").strip()
            init_args = literal(f"({init_text},)", "init_args") if init_text else ()
            parsed.append(("class", check["class"], init_args, check["method"], args,
                           match_mode, expected, original_args, make_cap(), make_cap()))
        else:
            parsed.append(("func", check["call"], (), None, args,
                           match_mode, expected, original_args, make_cap(), make_cap()))

    _callable = callable
    _isinstance = isinstance
    _type = type
    _getattr = getattr
    _sys = sys
    _describe_error = describe_error
    _values_equal = values_equal
    _safe_repr = safe_repr
    _filename = FILENAME
    _BaseException = BaseException
    _dict_get = dict.get
    _list_append = list.append

    def run_checks_bound(namespace: dict) -> list:
        results = []
        for (kind, target_name, init_args, method_name, args,
             match_mode, expected, original_args, (out, read_out), (err, read_err)) in parsed:
            call_label = f"{target_name}.{method_name}" if kind == "class" else target_name
            entry = {"call": call_label, "passed": False, "actual": None,
                     "stdout": "", "stderr": "", "truncated": False, "error": None}
            _list_append(results, entry)
            if kind == "class":
                cls_obj = _dict_get(namespace, target_name)
                if not _isinstance(cls_obj, _type):
                    if cls_obj is None:
                        msg = f"クラス {target_name} が見つかりません。class {target_name}: の形で書いてください。"
                    else:
                        msg = f"{target_name} はクラスではありません。class {target_name}: の形で書いてください。"
                    entry["error"] = {"kind": "grading", "name": "MissingClass",
                                      "message": msg,
                                      "file": _filename, "line": None, "column": None, "traceback": []}
                    continue
            else:
                function = _dict_get(namespace, target_name)
                if not _callable(function):
                    entry["error"] = {"kind": "grading", "name": "MissingFunction",
                                      "message": f"関数 {target_name} が見つかりません。名前とつづりを確認してください。",
                                      "file": _filename, "line": None, "column": None, "traceback": []}
                    continue
            prev_out, prev_err = _sys.stdout, _sys.stderr
            _sys.stdout = out
            _sys.stderr = err
            try:
                if kind == "class":
                    instance = cls_obj(*init_args)
                    method_fn = _getattr(instance, method_name)
                    actual = method_fn(*args)
                else:
                    actual = function(*args)
                entry["actual"] = _safe_repr(actual)
                if match_mode == "in":
                    matched = False
                    for cand in expected:
                        if _values_equal(actual, cand):
                            matched = True
                            break
                    entry["passed"] = matched
                else:
                    entry["passed"] = _values_equal(actual, expected)
                if original_args is not None and not _values_equal(args, original_args):
                    entry["passed"] = False
                    entry["error"] = {"kind": "grading", "name": "ArgumentChanged",
                                      "message": "引数で受け取ったデータが、呼び出しの後で変わっています。"
                                                 "元のデータは書き換えず、新しく作ったものを return してください。",
                                      "file": _filename, "line": None, "column": None, "traceback": []}
            except _BaseException as exc:  # プレイヤーの関数・メソッドのエラーも採点の結果として返す
                entry["error"] = _describe_error(exc)
            finally:
                _sys.stdout = prev_out
                _sys.stderr = prev_err
            entry["stdout"], out_truncated = read_out()
            entry["stderr"], err_truncated = read_err()
            entry["truncated"] = out_truncated or err_truncated
        return results

    return run_checks_bound


def run_checks(namespace: dict, checks: list) -> list:
    """プレイヤーの関数・メソッドを呼んで、返した値を期待した値と比べる。

    check（関数）  : {"call": 関数名, "args": "1, 2", "expect": "(1, 2)"}
    check（候補）  : {"call": 関数名, "args": "1, 2", "expect_in": "('up', 'left')"}
    check（クラス）: {"class": クラス名, "init_args": "10, 8, []", "method": メソッド名, "args": "(1, 2)", "expect": "True"}
    一致の条件：タプル・リスト・辞書・集合の中身も含めて再帰的に型が同じで値が一致。
    3 と 3.0、(1, 2) と [1, 2]、(3, 4) と (3.0, 4.0) は別物として扱う。
    """
    return _make_check_runner(checks)(namespace)


def run(source: str, checks: list | None = None, grading: bool = False,
        namespace: dict | None = None) -> dict:
    result = {"ok": True, "stdout": "", "stderr": "", "truncated": False, "error": None, "exit_code": None}
    if checks:
        result["checks"] = []
    _make_cap = make_capped_output
    _describe_error = describe_error
    out, read_out = _make_cap()
    err, read_err = _make_cap()
    try:
        code = compile(source, FILENAME, "exec")
    except SyntaxError as exc:
        result["ok"] = False
        result["error"] = _describe_error(exc)
        return result

    check_runner = _make_check_runner(checks) if checks else None
    _any = any
    _isinstance = isinstance
    _type = type
    _int = int
    _int_add = int.__add__
    _int_bit_length = int.bit_length
    _bool = bool
    _str = str
    _str_str = str.__str__
    _len = len
    _sys = sys
    _SystemExit = SystemExit
    _BaseException = BaseException
    _dict_get = dict.get
    _max_msg = MAX_ERROR_MESSAGE_CHARS
    _sink_hard = SESSION_HARD_OUTPUT_CHARS

    def safe_exit_code(code_val: object):
        if code_val is None:
            return None
        if _type(code_val) is _int:
            if _int_bit_length(code_val) <= 1000:
                return code_val
            return "<SystemExit（終了コードが大きすぎるため省略）>"
        if _isinstance(code_val, _int) and not _isinstance(code_val, _bool):
            val = _int_add(code_val, 0)
            if _int_bit_length(val) <= 1000:
                return val
            return "<SystemExit（終了コードが大きすぎるため省略）>"
        sink, _ = _make_cap(0, _sink_hard)
        prev_out, prev_err = _sys.stdout, _sys.stderr
        _sys.stdout = sink
        _sys.stderr = sink
        try:
            raw = code_val if _type(code_val) is _str else _str(code_val)
            text = raw if _type(raw) is _str else (_str_str(raw) if _isinstance(raw, _str) else "")
        except _BaseException:
            return "<SystemExit（終了コードを表示できません）>"
        finally:
            _sys.stdout = prev_out
            _sys.stderr = prev_err
        if _len(text) > _max_msg:
            return text[:_max_msg] + "…（長すぎるため省略しました）"
        return text

    player_builtins = dict(vars(builtins))
    player_builtins["__import__"] = _make_safe_import()
    if grading:
        player_builtins["input"] = _grading_input
    if namespace is None:
        namespace = {}
    namespace["__name__"] = "__main__"
    namespace["__builtins__"] = player_builtins
    prev_out, prev_err = _sys.stdout, _sys.stderr
    _sys.stdout = out
    _sys.stderr = err
    try:
        exec(code, namespace)
    except _SystemExit as exc:
        result["exit_code"] = safe_exit_code(exc.code)
    except _BaseException as exc:  # プレイヤーのコードのエラーはすべて結果として返す
        result["ok"] = False
        result["error"] = _describe_error(exc)
    finally:
        _sys.stdout = prev_out
        _sys.stderr = prev_err
    if check_runner is not None and result["ok"]:
        result["checks"] = check_runner(namespace)
        if _any(_dict_get(check, "truncated") for check in result["checks"]):
            result["truncated"] = True

    for key, reader in (("stdout", read_out), ("stderr", read_err)):
        text, truncated = reader()
        if truncated:
            result["truncated"] = True
        result[key] = text
    return result


class EchoInput(io.StringIO):
    """input() に渡す文字。読んだ行は端末と同じように出力にも表示する。

    標準入力が端末でないとき、組み込みの input() はプロンプトを sys.stdout に書き、
    sys.stdin.readline() で1行読む。入力が尽きたら EOFError になる（Python 本来の動き）。
    """

    def readline(self, size=-1):
        line = super().readline(size)
        if line:
            sys.stdout.write(line if line.endswith("\n") else line + "\n")
        return line


def _run_oneshot(source, checks, grading, token, json_encode, str_encode) -> bytes:
    """サンドボックスを入れてからプログラムを1回動かし、結果の JSON をバイト列で返す（パソコン版・ブラウザ版で共通）。"""
    install_sandbox()
    # sys.modules["__main__"] をプレイヤー用の空モジュールに差し替え、worker.py への到達を防ぐ。
    player_main = types.ModuleType("__main__")
    player_main.__file__ = FILENAME
    sys.modules["__main__"] = player_main
    result = run(source, checks, grading, namespace=player_main.__dict__)
    payload = {"token": token, "result": result} if token is not None else result
    return str_encode(json_encode(payload), "utf-8")


def _read_oneshot_request(text: str, json_decode) -> tuple:
    request = json_decode(text)
    source = request["code"]
    checks = request.get("checks")
    grading = bool(request.get("grading", False))
    token = request.get("token")
    stdin_text = request.get("stdin", "").replace("\r\n", "\n")
    sys.stdin = io.StringIO(stdin_text) if grading else EchoInput(stdin_text)
    return source, checks, grading, token


def web_oneshot(request_text: str) -> str:
    """ブラウザ版（Pyodide の Web Worker）で1回実行する。Worker は1回ごとに作り直す。"""
    _json_decode = _make_json_decoder(allow_nan=True)
    _json_encode = _make_json_encoder(ensure_ascii=False, allow_nan=False)
    source, checks, grading, token = _read_oneshot_request(request_text, _json_decode)
    return _one_frame_deeper(_run_oneshot, source, checks, grading, token, _json_encode, str.encode).decode("utf-8")


def _one_frame_deeper(func, *args):
    """関数を1段深いところから呼ぶ。

    パソコン版はプレイヤーのコードの外側に Python の呼び出しがもう1段（worker.py の本体 <module>）ある。
    ブラウザ版は JavaScript から直接呼ぶので1段少なく、再帰の上限（RecursionError）までの深さが1つずれる。
    ここで1段足して、出力される行数や呼び出しの流れをパソコン版と同じにする（CI の web-runner で確かめた）。
    """
    return func(*args)


def main() -> None:
    _json_decode = _make_json_decoder(allow_nan=True)
    _json_encode = _make_json_encoder(ensure_ascii=False, allow_nan=False)
    _str_encode = str.encode
    _OSError = OSError

    source, checks, grading, token = _read_oneshot_request(sys.stdin.read(), _json_decode)

    # 結果を書く出口を確保してから、標準出力（記述子1）を捨て先につなぎ替える。
    # プレイヤーのコードが sys.__stdout__ に直接書いても、結果の JSON は壊れない。
    result_fd = os.dup(1)
    devnull = os.open(os.devnull, os.O_WRONLY)
    os.dup2(devnull, 1)
    os.close(devnull)
    sys.__stdout__.flush()
    channel = os.fdopen(result_fd, "wb")  # サンドボックスの後では開けないので先に開く
    _write_bytes = channel.write
    _flush_out = channel.flush
    _close_out = channel.close

    raw = _run_oneshot(source, checks, grading, token, _json_encode, _str_encode)
    try:
        _write_bytes(raw)
        _flush_out()
    finally:
        try:
            _close_out()
        except _OSError:
            pass


def _make_state_converter():
    """JSON 由来の state 辞書の座標リストを、Python のタプル (x, y) へ変換する関数を返す。"""
    _dict = dict
    _list = list
    _tuple = tuple
    _isinstance = isinstance
    _dict_items = dict.items
    _point_keys = frozenset({"head", "target", "bonus"})
    _point_list_keys = frozenset({"body", "obstacles", "targets"})

    def convert_drone(raw: object) -> object:
        if not _isinstance(raw, _dict):
            return raw
        return {k: _tuple(v) if k == "pos" and _isinstance(v, _list) else v for k, v in _dict_items(raw)}

    def convert(raw_state: object) -> dict:
        if not _isinstance(raw_state, _dict):
            return {}
        result = {}
        for key, value in _dict_items(raw_state):
            if key in _point_keys and _isinstance(value, _list):
                result[key] = _tuple(value)
            elif key in _point_list_keys and _isinstance(value, _list):
                result[key] = [_tuple(item) if _isinstance(item, _list) else item for item in value]
            elif key == "drones" and _isinstance(value, _list):
                result[key] = [convert_drone(item) for item in value]
            else:
                result[key] = value
        return result

    return convert


def run_session_main() -> None:
    """常駐セッションモード（--session）。

    記述子 0（stdin）と 1（stdout）を両方退避して /dev/null へ差し替え、
    プレイヤーのコードがプロトコル入出力を盗み読み・破壊できないようにする。
    """
    proto_in_fd = os.dup(0)
    devnull_r = os.open(os.devnull, os.O_RDONLY)
    os.dup2(devnull_r, 0)
    os.close(devnull_r)

    proto_out_fd = os.dup(1)
    devnull_w = os.open(os.devnull, os.O_WRONLY)
    os.dup2(devnull_w, 1)
    os.close(devnull_w)
    sys.__stdout__.flush()

    proto_in = os.fdopen(proto_in_fd, "rb")
    proto_out = os.fdopen(proto_out_fd, "wb")
    sys.stdin = io.StringIO("")
    _read_line = proto_in.readline
    _close_in = proto_in.close
    _close_out = proto_out.close
    _OSError = OSError
    _StopIteration = StopIteration

    protocol = _session_protocol(proto_out.write, proto_out.flush)
    _send = protocol.send
    try:
        next(protocol)  # サンドボックスを入れて ready を送り、最初の1行を待つところまで進める
        while True:
            _send(_read_line())
    except _StopIteration:
        pass
    finally:
        for close_fn in (_close_in, _close_out):
            try:
                close_fn()
            except _OSError:
                pass


def web_session_begin(post_line):
    """ブラウザ版の常駐セッションを始める。post_line(文字列) は Worker から外へ1行送る関数。

    1行ずつ渡す関数 feed(line) -> bool（セッションが終わったら False）を返す。
    ジェネレーター本体は外に出さない（プレイヤーのコードから応答を偽造する手がかりを減らすため）。
    """
    sys.stdin = io.StringIO("")
    _decode = bytes.decode
    _encode = str.encode
    _StopIteration = StopIteration
    _deeper = _one_frame_deeper

    def write_bytes(raw: bytes) -> None:
        post_line(_decode(raw, "utf-8"))

    protocol = _session_protocol(write_bytes, lambda: None)
    _send = protocol.send
    finished = False
    try:
        next(protocol)
    except _StopIteration:
        finished = True

    def feed(line: str) -> bool:
        nonlocal finished
        if finished:
            return False
        try:
            _deeper(_send, _encode(line, "utf-8"))
            return True
        except _StopIteration:
            finished = True
            return False

    return feed


def _session_protocol(write_bytes, flush_out):
    """常駐セッションの本体（ジェネレーター）。受け取る1行は yield で受け取り、b"" で終わる。

    パソコン版は run_session_main() が標準入出力の記述子とつなぎ、ブラウザ版は web_session_begin() がつなぐ。
    """
    install_sandbox()
    # sys.modules["__main__"] をプレイヤー用の空モジュールに差し替え、worker.py への到達を防ぐ。
    player_main = types.ModuleType("__main__")
    player_main.__file__ = FILENAME
    sys.modules["__main__"] = player_main

    # プレイヤーコード実行前に必要な関数・型・メソッドをすべてローカルに束縛する。
    _json_encode = _make_json_encoder(ensure_ascii=True, allow_nan=False)
    _json_decode = _make_json_decoder(allow_nan=True)
    _write_bytes = write_bytes
    _flush_out = flush_out
    _monotonic = time.monotonic
    _compile = compile
    _exec = exec
    _callable = callable
    _isinstance = isinstance
    _type = type
    _str = str
    _int = int
    _dict = dict
    _list = list
    _tuple = tuple
    _frozenset = frozenset
    _dict_get = dict.get
    _len = len
    _range = range
    _str_encode = str.encode
    _bytes_decode = bytes.decode
    _SyntaxError = SyntaxError
    _BaseException = BaseException
    _OSError = OSError
    _StringIO = io.StringIO
    _sys = sys
    _describe_error = describe_error
    _make_capped_output = make_capped_output
    _safe_repr = safe_repr
    _convert_state = _make_state_converter()
    _filename = FILENAME
    _keep_chars = SESSION_OUTPUT_CHARS
    _hard_chars = SESSION_HARD_OUTPUT_CHARS
    _default_actions = SESSION_DEFAULT_ACTIONS
    _safe_import = _make_safe_import()
    _base_builtins = dict(vars(builtins))

    def game_error(name: str, message: str) -> dict:
        return {
            "kind": "game",
            "name": name,
            "message": message,
            "file": _filename,
            "line": None,
            "column": None,
            "traceback": [],
        }

    def invalid_action_error(function_name: str, value: object) -> dict:
        return game_error(
            "InvalidAction",
            f"{function_name}() は {allowed_actions_label} のどれかの文字列を返す必要があります"
            f"（返された値: {_safe_repr(value)}）。",
        )

    def send_packet(payload: dict) -> bool:
        raw = _str_encode(_json_encode(payload), "utf-8") + b"\n"
        try:
            _write_bytes(raw)
            _flush_out()
            return True
        except _OSError:
            return False

    def send_envelope(token: object, result: dict) -> bool:
        if token is not None:
            return send_packet({"token": token, "result": result})
        return send_packet(result)

    # Python 起動と install_sandbox() の完了を runner.py に通知する（init_timeout に起動時間を含めないため）。
    if not send_packet({"op": "ready"}):
        return

    raw_init = yield
    if not raw_init:
        return
    init_req = _json_decode(_bytes_decode(raw_init, "utf-8"))
    source = init_req["code"]
    entry_name = _dict_get(init_req, "entry", "update")
    raw_actions = _dict_get(init_req, "actions")
    if _isinstance(raw_actions, _list) and raw_actions:
        valid_actions_order = _tuple(_str(a) for a in raw_actions)
    else:
        valid_actions_order = _default_actions
    valid_actions_set = _frozenset(valid_actions_order)
    allowed_actions_label = "・".join(f"'{a}'" for a in valid_actions_order)
    init_token = _dict_get(init_req, "token")
    del init_req, raw_init

    t0 = _monotonic()
    init_out, read_init_out = _make_capped_output(_keep_chars, _hard_chars)
    init_err, read_init_err = _make_capped_output(_keep_chars, _hard_chars)
    init_result = {
        "protocol": 1,
        "op": "init",
        "ok": True,
        "stdout": "",
        "stderr": "",
        "truncated": False,
        "elapsed_ms": 0,
        "error": None,
    }

    namespace = player_main.__dict__
    player_builtins = _dict(_base_builtins)
    player_builtins["__import__"] = _safe_import
    namespace["__name__"] = "__main__"
    namespace["__builtins__"] = player_builtins

    compiled = None
    try:
        compiled = _compile(source, _filename, "exec")
    except _SyntaxError as exc:
        init_result["ok"] = False
        init_result["error"] = _describe_error(exc)

    if init_result["ok"]:
        _sys.stdin = _StringIO("")
        prev_out, prev_err = _sys.stdout, _sys.stderr
        _sys.stdout = init_out
        _sys.stderr = init_err
        try:
            _exec(compiled, namespace)
        except _BaseException as exc:
            init_result["ok"] = False
            init_result["error"] = _describe_error(exc)
        finally:
            _sys.stdout = prev_out
            _sys.stderr = prev_err

    entry_fn = None
    if init_result["ok"]:
        candidate = _dict_get(namespace, entry_name)
        if not _callable(candidate):
            init_result["ok"] = False
            init_result["error"] = {
                "kind": "game",
                "name": "MissingFunction",
                "message": f"関数 {entry_name} が見つかりません。def {entry_name}(state): の形で書いてください。",
                "file": _filename,
                "line": None,
                "column": None,
                "traceback": [],
            }
        else:
            entry_fn = candidate

    out_text, out_trunc = read_init_out()
    err_text, err_trunc = read_init_err()
    init_result["stdout"] = out_text
    init_result["stderr"] = err_text
    init_result["truncated"] = out_trunc or err_trunc
    init_result["elapsed_ms"] = _int((_monotonic() - t0) * 1000)
    if not send_envelope(init_token, init_result):
        return
    del init_token
    if not init_result["ok"]:
        return

    while True:
        raw_line = yield
        if not raw_line:
            break
        req = _json_decode(_bytes_decode(raw_line, "utf-8"))
        op = _dict_get(req, "op")
        token = _dict_get(req, "token")
        if op == "quit":
            send_envelope(token, {"protocol": 1, "op": "quit", "ok": True})
            break
        if op != "tick":
            if not send_envelope(token, {
                "protocol": 1,
                "op": _str(op or ""),
                "ok": False,
                "error": {
                    "kind": "crash",
                    "name": "BadRequest",
                    "message": f"対応していない操作です: {op}",
                    "file": None,
                    "line": None,
                    "column": None,
                    "traceback": [],
                },
            }):
                break
            continue

        seq = _dict_get(req, "seq", 0)
        raw_state = _dict_get(req, "state")
        py_state = _convert_state(raw_state)
        # 自由開発モード：behavior が "custom" のドローンは、プレイヤーの update_drone(state, drone) で動かす。
        # update が state を書き換えても影響しないよう、呼び出す前に別に変換しておく。
        custom_calls = []
        raw_drones = _dict_get(raw_state, "drones") if _isinstance(raw_state, _dict) else None
        if _isinstance(raw_drones, _list):
            for index in _range(_len(raw_drones)):
                raw_drone = raw_drones[index]
                if _isinstance(raw_drone, _dict) and _dict_get(raw_drone, "behavior") == "custom":
                    drone_state = _convert_state(raw_state)
                    custom_calls.append((_str(_dict_get(raw_drone, "id")), drone_state, drone_state["drones"][index]))
        del req, raw_line, raw_state, raw_drones

        t_tick = _monotonic()
        tick_out, read_tick_out = _make_capped_output(_keep_chars, _hard_chars)
        tick_err, read_tick_err = _make_capped_output(_keep_chars, _hard_chars)
        tick_result = {
            "protocol": 1,
            "op": "tick",
            "seq": seq,
            "ok": True,
            "action": None,
            "stdout": "",
            "stderr": "",
            "truncated": False,
            "elapsed_ms": 0,
            "error": None,
        }

        _sys.stdin = _StringIO("")
        prev_out, prev_err = _sys.stdout, _sys.stderr
        _sys.stdout = tick_out
        _sys.stderr = tick_err
        try:
            action = entry_fn(py_state)
            if _type(action) is _str and action in valid_actions_set:
                tick_result["action"] = action
            else:
                tick_result["ok"] = False
                tick_result["error"] = invalid_action_error(entry_name, action)
            if custom_calls and tick_result["ok"]:
                drone_fn = _dict_get(namespace, "update_drone")
                if not _callable(drone_fn):
                    tick_result["ok"] = False
                    tick_result["error"] = game_error(
                        "MissingFunction",
                        "関数 update_drone が見つかりません。自作コードで動くドローンには"
                        " def update_drone(state, drone): が必要です。",
                    )
                else:
                    drone_actions = {}
                    for drone_id, drone_state, drone in custom_calls:
                        action = drone_fn(drone_state, drone)
                        if _type(action) is not _str or action not in valid_actions_set:
                            tick_result["ok"] = False
                            tick_result["error"] = invalid_action_error("update_drone", action)
                            break
                        drone_actions[drone_id] = action
                    tick_result["drone_actions"] = drone_actions
        except _BaseException as exc:
            tick_result["ok"] = False
            tick_result["error"] = _describe_error(exc)
        finally:
            _sys.stdout = prev_out
            _sys.stderr = prev_err

        out_text, out_trunc = read_tick_out()
        err_text, err_trunc = read_tick_err()
        tick_result["stdout"] = out_text
        tick_result["stderr"] = err_text
        tick_result["truncated"] = out_trunc or err_trunc
        tick_result["elapsed_ms"] = _int((_monotonic() - t_tick) * 1000)
        if not send_envelope(token, tick_result):
            break
        del token


if __name__ == "__main__":
    if "--session" in sys.argv[1:]:
        run_session_main()
    else:
        main()
