# This example is safe to run: it reads the current screen and sends no actions.
import platform
import sys
import poki

screen = poki.look()
ci_mode = bool(globals().get("PROBE_CI", False))
ci_do = None
if ci_mode:
    # CI uses a fixture host, so this exercises the do wrapper without sending device input.
    ci_do = poki.do([], "Verify the Python do wrapper using a CI fixture.", note="CI fixture bridge check")

do_ok = (not ci_mode) or (ci_do is not None and ci_do.get("text") == "POKI_PROBE_DO_OK")
probe_payload = {
    "ok": bool(screen.get("ok")) and do_ok,
    "result": "Poki look/do host bridge completed",
    "runtime": sys.version.split()[0],
    "platform": sys.platform,
    "system": platform.system(),
    "hostRoundTrip": screen.get("text") == "POKI_PROBE_LOOK_OK" and do_ok,
    "hostChecks": {
        "look": screen.get("tool") == "look" and bool(screen.get("ok")),
        "do": do_ok,
    },
}
print("Poki look result:")
print(screen.get("text", ""))
if ci_do is not None:
    print("Poki do fixture result:")
    print(ci_do.get("text", ""))
