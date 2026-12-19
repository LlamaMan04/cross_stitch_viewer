"""Measure a Windows release worker's startup, transfer, and sampled peak memory."""
import ctypes
import pathlib
import statistics
import struct
import subprocess
import threading
import time
from ctypes import wintypes


class MemoryCounters(ctypes.Structure):
    """Windows process memory counters returned by GetProcessMemoryInfo."""
    _fields_ = [('cb', wintypes.DWORD), ('PageFaultCount', wintypes.DWORD)] + [
        (name, ctypes.c_size_t) for name in (
            'PeakWorkingSetSize', 'WorkingSetSize', 'QuotaPeakPagedPoolUsage',
            'QuotaPagedPoolUsage', 'QuotaPeakNonPagedPoolUsage',
            'QuotaNonPagedPoolUsage', 'PagefileUsage', 'PeakPagefileUsage')]


def measure(executable, source):
    """Run one protocol job and sample its OS-reported peak working set."""
    start = time.perf_counter()
    child = subprocess.Popen([str(executable)], stdin=subprocess.PIPE,
                             stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    peak = [0]
    stop = threading.Event()
    query = ctypes.windll.psapi.GetProcessMemoryInfo
    query.argtypes = [wintypes.HANDLE, ctypes.POINTER(MemoryCounters), wintypes.DWORD]

    def sample():
        """Sample while the process is live; short-lived peaks can be missed."""
        while not stop.is_set():
            counters = MemoryCounters()
            counters.cb = ctypes.sizeof(counters)
            if query(int(child._handle), ctypes.byref(counters), counters.cb):
                peak[0] = max(peak[0], counters.PeakWorkingSetSize)
            time.sleep(.001)

    thread = threading.Thread(target=sample)
    thread.start()
    try:
        hello = child.stdout.read(12)
        ready = time.perf_counter()
        if hello != struct.pack('<III', 8, 2, 256 * 1024 * 1024):
            raise RuntimeError('unexpected worker handshake')
        child.stdin.write(struct.pack('<IIIIII', 20 + len(source), 2, 1, 1,
                                      256 * 1024 * 1024, len(source)))
        child.stdin.write(source)
        child.stdin.close()
        sent = time.perf_counter()
        response = child.stdout.read()
        code = child.wait()
        finished = time.perf_counter()
        if code or len(response) != 20 or struct.unpack('<IIIII', response)[:4] != (16, 2, 1, 1):
            raise RuntimeError('worker inspection failed')
        return (1000 * (ready - start), 1000 * (sent - ready),
                1000 * (finished - start), peak[0] / 1024 / 1024)
    finally:
        stop.set()
        thread.join()
        if child.poll() is None:
            child.kill()
            child.wait()
        child.stdout.close()
        child.stderr.close()


def main():
    """Print medians for the fixture and the same PDF padded to 10 MiB."""
    root = pathlib.Path(__file__).resolve().parents[2]
    executable = root / 'build/windows/x64/runner/Release/pdfium_worker.exe'
    fixture = (root / 'test/parser/engine_fixtures/vector_grid_text.pdf').read_bytes()
    for name, source in [('fixture', fixture),
                         ('10 MiB padded', fixture + b' ' * (10 * 1024 * 1024 - len(fixture)))]:
        results = [measure(executable, source) for _ in range(5)]
        medians = [statistics.median(column) for column in zip(*results)]
        print(f'{name}: bytes={len(source)}, startup_ms={medians[0]:.2f}, '
              f'transfer_ms={medians[1]:.2f}, total_ms={medians[2]:.2f}, '
              f'sampled_peak_working_set_MiB={medians[3]:.2f}')


if __name__ == '__main__':
    main()
