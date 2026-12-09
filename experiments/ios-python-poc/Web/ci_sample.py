import sys
import poki
import screen

async def main():
    info = await poki.get_info()
    print(f"Python: {sys.version.split()[0]}")
    print(f"Host: {info['host']} (API {info['apiVersion']})")

    reply = await poki.echo("POKI_ECHO_OK")
    print(f"Host echo: {reply['echo']}")
    log_reply = await poki.log("The editable Python script reached the isolated host bridge.")

    capture_safe = False
    try:
        await screen.capture()
    except RuntimeError as error:
        capture_safe = str(error).startswith("No user-authorized screen frame is available.")
        print(f"Screen capture unavailable: {error}")

    ocr_safe = False
    try:
        await screen.recognize_text()
    except RuntimeError as error:
        ocr_safe = str(error).startswith("No user-authorized screen frame is available.")
        print(f"Screen OCR unavailable: {error}")

    fixture_lines = await screen._ci_ocr_fixture()
    fixture_passed = any("LOCAL OCR OK" in line.upper() for line in fixture_lines)
    print(f"Vision OCR in-memory fixture recognized expected phrase: {fixture_passed}")

    global _poki_host_checks
    _poki_host_checks = {
        "get_info": info.get("host") == "Poki Python POC" and info.get("apiVersion") == 2,
        "echo": reply.get("echo") == "POKI_ECHO_OK",
        "log": log_reply.get("logged") is True,
        "screen_capture": capture_safe,
        "screen_ocr_no_frame": ocr_safe,
        "vision_ocr_fixture": fixture_passed,
    }
    print(f"Host checks: {_poki_host_checks}")

await main()
