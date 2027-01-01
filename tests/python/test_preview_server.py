"""プレビュー用サーバー（runners/web/preview_server.py）のテスト。"""

import http.client
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from urllib.parse import urlsplit

SERVER = Path(__file__).resolve().parents[2] / "runners" / "web" / "preview_server.py"


class PreviewServerTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory(prefix="プレビュー テスト")
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name) / "site"
        self.folder.mkdir()
        (self.folder / "index.html").write_text("<h1>こんにちは</h1>", encoding="utf-8")
        (self.folder / "script.js").write_text("1", encoding="utf-8")
        (self.folder / "secret.txt").write_text("秘密", encoding="utf-8")
        (self.folder.parent / "outside.html").write_text("外", encoding="utf-8")
        self.process = subprocess.Popen([sys.executable, "-I", "-X", "utf8", str(SERVER), str(self.folder)],
                                        stdin=subprocess.PIPE, stdout=subprocess.PIPE)
        self.addCleanup(self._close)
        self.url = urlsplit(self.process.stdout.readline().decode().strip())

    def _close(self):
        self.process.stdin.close()
        self.process.wait(timeout=10)
        self.process.stdout.close()

    def _get(self, path: str, method: str = "GET", **headers):
        connection = http.client.HTTPConnection("127.0.0.1", self.url.port, timeout=10)
        self.addCleanup(connection.close)
        connection.request(method, path, headers=headers)
        response = connection.getresponse()
        return response, response.read().decode("utf-8", "replace")

    def test_serves_the_page_with_protection(self):
        self.assertEqual(self.url.hostname, "127.0.0.1")
        response, body = self._get(self.url.path)
        self.assertEqual((response.status, body), (200, "<h1>こんにちは</h1>"))
        self.assertEqual(response.headers["Content-Type"], "text/html; charset=utf-8")
        self.assertIn("default-src 'none'", response.headers["Content-Security-Policy"])
        # allow-forms がないと submit イベントが起きない。送信そのものは form-action で止める
        self.assertIn("allow-forms", response.headers["Content-Security-Policy"])
        self.assertIn("form-action 'none'", response.headers["Content-Security-Policy"])
        self.assertEqual(self._get(self.url.path + "script.js?v=1")[0].headers["Content-Type"], "text/javascript; charset=utf-8")

    def test_refuses_everything_else(self):
        for path, status in [("/", 403), ("/index.html", 403), (self.url.path + "secret.txt", 404), (self.url.path + "none.html", 404),
                             (self.url.path + "../outside.html", 404), (self.url.path + "..%2foutside.html", 404),
                             (self.url.path + "..\\outside.html", 404)]:
            with self.subTest(path=path):
                self.assertEqual(self._get(path)[0].status, status)
        self.assertEqual(self._get(self.url.path, Host="evil.example")[0].status, 403)
        self.assertEqual(self._get(self.url.path, method="POST")[0].status, 501)

    def test_stops_when_the_game_goes_away(self):
        self.process.stdin.close()
        self.assertEqual(self.process.wait(timeout=10), 0)


if __name__ == "__main__":
    unittest.main()
