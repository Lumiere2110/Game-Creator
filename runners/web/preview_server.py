"""プレイヤーのページを、この PC の中だけで見られるようにする小さなサーバー。

    python -I -X utf8 preview_server.py <ファイルの入ったフォルダ>

起動すると、開く URL を1行だけ標準出力に書く。標準入力が閉じると終わる（ゲームが終わると必ず止まる）。

安全のための決まり：
- 127.0.0.1 の空いているポートだけで待つ。同じ PC の外からは届かない。
- URL に、起動のたびに変わる合い言葉を入れる。Host も確かめる（ほかのサイトから読まれないように）。
- 渡すのは、決まった種類の名前のファイルだけ。フォルダの外や下のフォルダは見せない。
- 外部への通信を CSP で止める。フォームの送信先も form-action で止め、別のページへの埋め込みもできない。
  allow-forms がないと、ブラウザーは submit イベントも起こさない（フォームのレッスンが動かなくなる）。
"""

import re
import secrets
import sys
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

FILE_NAME = re.compile(r"[a-z0-9][a-z0-9_-]{0,40}\.(html|css|js|svg)")
TYPES = {"html": "text/html", "css": "text/css", "js": "text/javascript", "svg": "image/svg+xml"}
CSP = ("default-src 'none'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; "
       "form-action 'none'; base-uri 'none'; frame-ancestors 'none'; sandbox allow-scripts allow-same-origin allow-modals allow-forms")


def make_server(folder: Path) -> tuple[ThreadingHTTPServer, str]:
    token = secrets.token_urlsafe(24)

    class Handler(BaseHTTPRequestHandler):
        def do_GET(self) -> None:
            host = f"127.0.0.1:{self.server.server_address[1]}"
            path = self.path.partition("?")[0]
            prefix = f"/{token}/"
            if self.headers.get("Host") != host or not path.startswith(prefix):
                self._send(403, b"", "text/plain")
                return
            name = path[len(prefix):] or "index.html"
            match = FILE_NAME.fullmatch(name)
            target = folder / name
            if match is None or target.is_symlink() or not target.is_file():
                self._send(404, "ファイルがありません".encode(), "text/plain")
                return
            self._send(200, target.read_bytes(), TYPES[match.group(1)])

        def _send(self, status: int, body: bytes, kind: str) -> None:
            self.send_response(status)
            self.send_header("Content-Type", f"{kind}; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-store")
            self.send_header("Content-Security-Policy", CSP)
            self.send_header("X-Content-Type-Options", "nosniff")
            self.send_header("Referrer-Policy", "no-referrer")
            self.send_header("Cross-Origin-Resource-Policy", "same-origin")
            self.end_headers()
            self.wfile.write(body)

        def log_message(self, *_args) -> None:
            pass

    server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    server.daemon_threads = True
    return server, f"http://127.0.0.1:{server.server_address[1]}/{token}/"


def main() -> None:
    server, url = make_server(Path(sys.argv[1]).resolve())
    threading.Thread(target=server.serve_forever, daemon=True).start()
    print(url, flush=True)
    sys.stdin.buffer.read()  # ゲームとのつながりが切れるまで待つ
    server.shutdown()


if __name__ == "__main__":
    main()
