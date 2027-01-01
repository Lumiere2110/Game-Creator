"""配布の試作。空白と日本語の入ったフォルダに、必要な物だけを置いて動かし、大きさを測る。配布物にはまだ入れない。

    python tests/c/trial_package.py <作るフォルダ>
"""

import json
import os
import shutil
import subprocess
import sys
import time
import zipfile
from pathlib import Path

import wasmtime

ROOT = Path(__file__).resolve().parents[2]


def main() -> int:
    place = Path(sys.argv[1]) / "ゲーム 試作"
    for name in ("python", "c"):
        shutil.copytree(ROOT / "runners" / name, place / "runners" / name, ignore=shutil.ignore_patterns("__pycache__"))
    shutil.copytree(Path(wasmtime.__file__).parent, place / "site" / "wasmtime", ignore=shutil.ignore_patterns("__pycache__"))
    request = place / "依頼.json"
    request.write_text(json.dumps({"code": '#include <stdio.h>\nint main(void) { puts("配布の試作"); return 0; }\n'}), encoding="utf-8")
    times = []
    for _ in range(3):  # 1回目は、部品のハッシュも確かめる
        begin = time.monotonic()
        done = subprocess.run([sys.executable, str(place / "runners/c/runner.py"), "--request-file", str(request)], capture_output=True, check=True)
        times.append(round(time.monotonic() - begin, 2))
        answer = json.loads(done.stdout)
        if answer["stdout"] != "配布の試作\n":
            print(answer, done.stderr.decode("utf-8", "replace"))
            return 1
    archive = Path(sys.argv[1]) / "trial.zip"
    with zipfile.ZipFile(archive, "w", zipfile.ZIP_DEFLATED, compresslevel=6) as file:
        for path in place.rglob("*"):
            if path.is_file():
                file.write(path, path.relative_to(place))
    size = sum(path.stat().st_size for path in place.rglob("*") if path.is_file())
    print(f"配布の試作 {sys.platform}（CPU {os.cpu_count()} 個）: 増える大きさ zip {archive.stat().st_size / 1e6:.1f} MB、展開後 {size / 1e6:.1f} MB、"
          f"コンパイルから実行まで {times} 秒（1回目は確認つき）")
    return 0


if __name__ == "__main__":
    for stream in (sys.stdout, sys.stderr):
        stream.reconfigure(encoding="utf-8", errors="replace")
    sys.exit(main())
