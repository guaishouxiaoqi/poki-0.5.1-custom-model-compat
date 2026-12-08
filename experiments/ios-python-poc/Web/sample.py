import sys
import poki

async def main():
    info = await poki.get_info()
    print(f"Python: {sys.version.split()[0]}")
    print(f"Host: {info['host']} (API {info['apiVersion']})")

    reply = await poki.echo("POKI_ECHO_OK")
    print(f"Host echo: {reply['echo']}")
    log_reply = await poki.log("The editable Python script reached the isolated host bridge.")
    global _poki_host_checks
    _poki_host_checks = {
        "get_info": info.get("host") == "Poki Python POC" and info.get("apiVersion") == 1,
        "echo": reply.get("echo") == "POKI_ECHO_OK",
        "log": log_reply.get("logged") is True,
    }
    print(f"Host checks: {_poki_host_checks}")

await main()
