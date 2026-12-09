# Fixed, bundled validation code. Never accept user-provided source or arguments.
import platform
import sys

# Deterministic arithmetic and text only: no network, filesystem, subprocess, or input.
_total = sum(range(1, 101))
probe_payload = {
    "ok": _total == 5050,
    "result": "sum(1..100)=5050; CPython embedded successfully",
    "runtime": sys.version.split()[0],
    "platform": sys.platform,
    "system": platform.system(),
}
