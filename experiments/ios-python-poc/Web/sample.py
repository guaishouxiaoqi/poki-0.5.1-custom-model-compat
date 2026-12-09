import sys
import poki
import screen

async def main():
    info = await poki.get_info()
    print(f"Python: {sys.version.split()[0]}")
    print(f"Host: {info['host']} (API {info['apiVersion']})")

    reply = await poki.echo("POKI_ECHO_OK")
    print(f"Host echo: {reply['echo']}")
    await poki.log("The editable Python script reached the isolated host bridge.")

    try:
        lines = await screen.recognize_text()
        if lines:
            print("On-device OCR rows (full-frame normalized bounds; origin top-left, y increases downward):")
            for line in lines:
                position = line["position"]
                print(
                    f"{line['text']} | confidence={line['confidence']:.3f} | "
                    f"x={position['x']:.3f}, y={position['y']:.3f}, "
                    f"width={position['width']:.3f}, height={position['height']:.3f}"
                )
        else:
            print("On-device OCR: no text was recognized in the latest authorized frame.")
    except RuntimeError as error:
        print(f"Screen OCR unavailable: {error}")

await main()
