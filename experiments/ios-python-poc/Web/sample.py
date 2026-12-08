import sys
import poki

async def main():
    info = await poki.get_info()
    print(f"Python: {sys.version.split()[0]}")
    print(f"Host: {info['host']} (API {info['apiVersion']})")

    reply = await poki.echo("POKI_ECHO_OK")
    print(f"Host echo: {reply['echo']}")
    await poki.log("The editable Python script reached the isolated host bridge.")

await main()
