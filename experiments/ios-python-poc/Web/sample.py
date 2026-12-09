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

    frame_received = False
    safe_no_frame = False
    try:
        frame = await screen.capture()
        image = frame["image"]
        frame_received = (
            isinstance(image, bytes)
            and frame["width"] > 0
            and frame["height"] > 0
            and frame["mime_type"] == "image/jpeg"
        )
        if frame_received:
            print(
                f"Screen frame: {frame['width']} × {frame['height']} px; "
                f"{len(image)} JPEG bytes (memory only)"
            )
        else:
            print("Screen frame check failed: invalid image or dimensions")
    except RuntimeError as error:
        safe_no_frame = str(error).startswith("No user-authorized screen frame is available.")
        print(f"Screen capture unavailable: {error}")

    global _poki_host_checks
    _poki_host_checks = {
        "get_info": info.get("host") == "Poki Python POC" and info.get("apiVersion") == 2,
        "echo": reply.get("echo") == "POKI_ECHO_OK",
        "log": log_reply.get("logged") is True,
        "screen_capture": frame_received or safe_no_frame,
    }
    print(f"Host checks: {_poki_host_checks}")

await main()
