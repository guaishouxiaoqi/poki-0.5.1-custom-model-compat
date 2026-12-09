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
    fixture_structure_valid = bool(fixture_lines) and all(
        isinstance(line, dict)
        and isinstance(line.get("text"), str)
        and isinstance(line.get("confidence"), (int, float))
        and not isinstance(line.get("confidence"), bool)
        and 0.0 <= line["confidence"] <= 1.0
        and isinstance(line.get("position"), dict)
        and all(
            key in line["position"]
            and isinstance(line["position"][key], (int, float))
            and not isinstance(line["position"][key], bool)
            and 0.0 <= line["position"][key] <= 1.0
            for key in ("x", "y", "width", "height")
        )
        and line["position"]["x"] + line["position"]["width"] <= 1.000001
        and line["position"]["y"] + line["position"]["height"] <= 1.000001
        for line in fixture_lines
    )
    fixture_phrase_recognized = any(
        "LOCAL OCR OK" in line["text"].upper() for line in fixture_lines
    )
    fixture_position_valid = any(
        "LOCAL OCR OK" in line["text"].upper()
        and 0.02 <= line["position"]["x"] <= 0.12
        and 0.04 <= line["position"]["y"] <= 0.35
        and 0.35 <= line["position"]["width"] <= 0.95
        and 0.10 <= line["position"]["height"] <= 0.50
        for line in fixture_lines
    )
    fixture_passed = fixture_structure_valid and fixture_phrase_recognized and fixture_position_valid
    print(f"Vision OCR in-memory fixture structured fields valid: {fixture_structure_valid}")
    print(f"Vision OCR in-memory fixture recognized expected phrase: {fixture_phrase_recognized}")
    print(f"Vision OCR in-memory fixture position matches known top-left placement: {fixture_position_valid}")

    global _poki_host_checks
    _poki_host_checks = {
        "get_info": info.get("host") == "Poki Python POC" and info.get("apiVersion") == 3,
        "echo": reply.get("echo") == "POKI_ECHO_OK",
        "log": log_reply.get("logged") is True,
        "screen_capture": capture_safe,
        "screen_ocr_no_frame": ocr_safe,
        "vision_ocr_fixture": fixture_phrase_recognized,
        "vision_ocr_structure": fixture_structure_valid,
        "vision_ocr_position": fixture_position_valid,
        "vision_ocr_structured_fixture": fixture_passed,
    }
    print(f"Host checks: {_poki_host_checks}")

await main()
