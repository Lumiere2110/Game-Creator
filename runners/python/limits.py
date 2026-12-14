"""実行プロセスに OS の機能で制限をかける。

- Windows：Job Object（プロセスのメモリ上限、子プロセスの禁止、CPU 時間の上限）
- Linux / macOS：setrlimit（アドレス空間、CPU 時間、書き込めるファイルサイズ 0）

使い方：
    limiter = ProcessLimiter(memory_bytes, cpu_seconds)
    proc = subprocess.Popen(..., **limiter.popen_kwargs())
    limiter.attach(proc)   # Windows ではここで Job Object に入れる
    ...
    limiter.close()

worker.py は標準入力を読み終えるまでプレイヤーのコードを動かさない。
runner.py は attach() の後で標準入力を書くので、制限が付く前にプレイヤーのコードが動くことはない。
"""

import subprocess
import sys


class ProcessLimiter:
    def __init__(self, memory_bytes: int, cpu_seconds: float):
        self.memory_bytes = int(memory_bytes)
        self.cpu_seconds = max(1, int(cpu_seconds + 0.999))
        self._job = None

    def popen_kwargs(self) -> dict:
        if sys.platform == "win32":
            return {"creationflags": subprocess.CREATE_NO_WINDOW}
        return {"preexec_fn": self._posix_preexec}

    def _posix_preexec(self) -> None:  # 子プロセスの中で、worker が動き出す前に呼ばれる
        import resource

        def set_limit(name: str, value: int) -> None:
            kind = getattr(resource, name, None)
            if kind is None:
                return
            try:
                resource.setrlimit(kind, (value, value))
            except (ValueError, OSError):
                pass  # macOS は RLIMIT_AS を下げられないことがある

        set_limit("RLIMIT_AS", self.memory_bytes)
        set_limit("RLIMIT_CPU", self.cpu_seconds)
        set_limit("RLIMIT_FSIZE", 0)
        set_limit("RLIMIT_CORE", 0)

    def attach(self, proc: subprocess.Popen) -> None:
        if sys.platform == "win32":
            self._job = _WindowsJob(self.memory_bytes, self.cpu_seconds)
            self._job.assign(proc.pid)

    def close(self) -> None:
        if self._job is not None:
            self._job.close()
            self._job = None


if sys.platform == "win32":
    import ctypes
    from ctypes import wintypes

    _kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)

    class _IO_COUNTERS(ctypes.Structure):
        _fields_ = [(name, ctypes.c_ulonglong) for name in (
            "ReadOperationCount", "WriteOperationCount", "OtherOperationCount",
            "ReadTransferCount", "WriteTransferCount", "OtherTransferCount")]

    class _BASIC_LIMITS(ctypes.Structure):
        _fields_ = [
            ("PerProcessUserTimeLimit", ctypes.c_int64),
            ("PerJobUserTimeLimit", ctypes.c_int64),
            ("LimitFlags", wintypes.DWORD),
            ("MinimumWorkingSetSize", ctypes.c_size_t),
            ("MaximumWorkingSetSize", ctypes.c_size_t),
            ("ActiveProcessLimit", wintypes.DWORD),
            ("Affinity", ctypes.c_size_t),
            ("PriorityClass", wintypes.DWORD),
            ("SchedulingClass", wintypes.DWORD),
        ]

    class _EXTENDED_LIMITS(ctypes.Structure):
        _fields_ = [
            ("BasicLimitInformation", _BASIC_LIMITS),
            ("IoInfo", _IO_COUNTERS),
            ("ProcessMemoryLimit", ctypes.c_size_t),
            ("JobMemoryLimit", ctypes.c_size_t),
            ("PeakProcessMemoryUsed", ctypes.c_size_t),
            ("PeakJobMemoryUsed", ctypes.c_size_t),
        ]

    _JobObjectExtendedLimitInformation = 9
    _LIMIT_ACTIVE_PROCESS = 0x0008
    _LIMIT_PROCESS_TIME = 0x0002
    _LIMIT_PROCESS_MEMORY = 0x0100
    _LIMIT_DIE_ON_UNHANDLED_EXCEPTION = 0x0400
    _LIMIT_KILL_ON_JOB_CLOSE = 0x2000
    _PROCESS_SET_QUOTA = 0x0100
    _PROCESS_TERMINATE = 0x0001

    _kernel32.CreateJobObjectW.restype = wintypes.HANDLE
    _kernel32.CreateJobObjectW.argtypes = [ctypes.c_void_p, wintypes.LPCWSTR]
    _kernel32.SetInformationJobObject.restype = wintypes.BOOL
    _kernel32.SetInformationJobObject.argtypes = [wintypes.HANDLE, ctypes.c_int, ctypes.c_void_p, wintypes.DWORD]
    _kernel32.OpenProcess.restype = wintypes.HANDLE
    _kernel32.OpenProcess.argtypes = [wintypes.DWORD, wintypes.BOOL, wintypes.DWORD]
    _kernel32.AssignProcessToJobObject.restype = wintypes.BOOL
    _kernel32.AssignProcessToJobObject.argtypes = [wintypes.HANDLE, wintypes.HANDLE]
    _kernel32.CloseHandle.argtypes = [wintypes.HANDLE]

    class _WindowsJob:
        def __init__(self, memory_bytes: int, cpu_seconds: int):
            self.handle = _kernel32.CreateJobObjectW(None, None)
            if not self.handle:
                raise ctypes.WinError(ctypes.get_last_error())
            info = _EXTENDED_LIMITS()
            basic = info.BasicLimitInformation
            basic.LimitFlags = (_LIMIT_ACTIVE_PROCESS | _LIMIT_PROCESS_TIME | _LIMIT_PROCESS_MEMORY
                                | _LIMIT_DIE_ON_UNHANDLED_EXCEPTION | _LIMIT_KILL_ON_JOB_CLOSE)
            basic.ActiveProcessLimit = 1  # worker 自身だけ。子プロセスは作れない
            basic.PerProcessUserTimeLimit = cpu_seconds * 10_000_000  # 100ns 単位
            info.ProcessMemoryLimit = memory_bytes
            if not _kernel32.SetInformationJobObject(
                    self.handle, _JobObjectExtendedLimitInformation, ctypes.byref(info), ctypes.sizeof(info)):
                error = ctypes.get_last_error()
                self.close()
                raise ctypes.WinError(error)

        def assign(self, pid: int) -> None:
            process = _kernel32.OpenProcess(_PROCESS_SET_QUOTA | _PROCESS_TERMINATE, False, pid)
            if not process:
                raise ctypes.WinError(ctypes.get_last_error())
            try:
                if not _kernel32.AssignProcessToJobObject(self.handle, process):
                    raise ctypes.WinError(ctypes.get_last_error())
            finally:
                _kernel32.CloseHandle(process)

        def close(self) -> None:
            if self.handle:
                _kernel32.CloseHandle(self.handle)  # KILL_ON_JOB_CLOSE：残っていれば終了させる
                self.handle = None
