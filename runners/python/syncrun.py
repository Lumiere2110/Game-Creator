"""async で書いた処理を、待ちが起きない環境（パソコン版）でその場で最後まで動かす。

採点（grader.py）と常駐セッション（runner.py）は、ブラウザ版（Pyodide）と同じコードを使うため async で書いてある。
パソコン版では待ちの部分（プロセスの読み書き）が同期的に終わるので、イベントループなしで動かせる。
"""


def run_sync(coro):
    """コルーチンを1回で最後まで動かして値を返す。途中で本当に待ちが起きたら誤りとして止める。"""
    try:
        coro.send(None)
    except StopIteration as stop:
        return stop.value
    coro.close()
    raise RuntimeError("同期実行の途中で待ちが発生しました（パソコン版では起きないはずの状態です）")
