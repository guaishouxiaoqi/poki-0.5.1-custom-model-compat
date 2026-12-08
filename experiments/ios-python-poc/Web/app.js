const editor = document.getElementById("script");
const output = document.getElementById("output");
const status = document.getElementById("status");
const runButton = document.getElementById("run");
const saveButton = document.getElementById("save");
const clearButton = document.getElementById("clear");

let pyodide = null;
let runtimePromise = null;
let outputText = "";
let isRunning = false;
const isCI = new URLSearchParams(window.location.search).get("ci") === "1";

function showStatus(message) {
  status.textContent = message;
}

function appendOutput(text) {
  const chunk = String(text);
  outputText += chunk;
  output.textContent = outputText || "（无输出）";
  output.scrollTop = output.scrollHeight;
}

function appendPythonLine(text) {
  appendOutput(`${String(text)}\n`);
}

function nativeHandler() {
  const handler = window.webkit?.messageHandlers?.poki;
  if (!handler) throw new Error("Native host bridge is unavailable");
  return handler;
}

async function callNative(method, payload = {}) {
  const result = await nativeHandler().postMessage({ method, payload });
  if (result && typeof result === "object" && result.error) {
    throw new Error(result.error);
  }
  return result;
}

async function loadSavedScript() {
  try {
    const value = await callNative(isCI ? "get_ci_script" : "load_script");
    if (typeof value === "string") editor.value = value;
  } catch (error) {
    showStatus(`读取脚本失败：${error.message || error}`);
  }
}

function installPythonHostModule(runtime) {
  runtime.registerJsModule("poki_host", {
    get_info: async () => JSON.stringify(await callNative("get_info")),
    echo: async (message) => JSON.stringify(await callNative("echo", { message: String(message) })),
    log: async (message) => JSON.stringify(await callNative("log", { message: String(message) })),
  });
  runtime.FS.writeFile(
    "/home/pyodide/poki.py",
    [
      "import json",
      "from poki_host import get_info as _get_info, echo as _echo, log as _log",
      "async def get_info():",
      "    return json.loads(await _get_info())",
      "async def echo(message):",
      "    return json.loads(await _echo(str(message)))",
      "async def log(message):",
      "    return json.loads(await _log(str(message)))",
      "",
    ].join("\n"),
  );
  runtime.runPython("import sys; sys.path.insert(0, '/home/pyodide')");
}

async function ensureRuntime() {
  if (pyodide) return pyodide;
  if (runtimePromise) return runtimePromise;

  runtimePromise = (async () => {
    showStatus("正在载入本地 Python 运行时…");
    if (typeof window.loadPyodide !== "function") {
      throw new Error("Pyodide loader 未能从本地资源加载");
    }
    const indexURL = new URL("./runtime/", window.location.href).href;
    const runtime = await window.loadPyodide({ indexURL });
    runtime.setStdout({ batched: appendPythonLine });
    runtime.setStderr({ batched: appendPythonLine });
    installPythonHostModule(runtime);
    pyodide = runtime;
    showStatus(`Python ${await runtime.runPythonAsync("import sys; sys.version.split()[0]")} 已就绪`);
    return runtime;
  })();

  try {
    return await runtimePromise;
  } catch (error) {
    runtimePromise = null;
    throw error;
  }
}

async function saveCurrentScript() {
  if (editor.value.length > 20000) {
    throw new Error("脚本超过 20,000 字符上限");
  }
  await callNative("save_script", { source: editor.value });
}

async function reportCI(result, enabled) {
  if (!isCI || !enabled) return;
  try {
    await callNative("ci_result", result);
  } catch (error) {
    appendOutput(`\nCI receipt 写入失败：${error.message || error}\n`);
  }
}

async function runScript({ ci = false } = {}) {
  if (isRunning) return;
  isRunning = true;
  runButton.disabled = true;
  saveButton.disabled = true;
  outputText = "";
  output.textContent = "";
  let runtimeVersion = "";
  let errorText = "";
  let succeeded = false;
  let hostChecks = {};
  showStatus("正在准备运行…");

  try {
    await saveCurrentScript();
    const runtime = await ensureRuntime();
    runtimeVersion = await runtime.runPythonAsync("import sys; sys.version.split()[0]");
    showStatus("正在执行用户脚本…");
    await runtime.runPythonAsync(editor.value);
    if (ci) {
      const checksJSON = await runtime.runPythonAsync("import json; json.dumps(globals().get('_poki_host_checks', {}))");
      hostChecks = JSON.parse(checksJSON);
    }
    succeeded = true;
    showStatus("运行完成");
  } catch (error) {
    errorText = String(error?.stack || error?.message || error);
    appendOutput(`${errorText}\n`);
    showStatus("运行失败；可查看下方错误输出");
  } finally {
    const hostRoundTrip = hostChecks.get_info === true
      && hostChecks.echo === true
      && hostChecks.log === true
      && outputText.includes("Host echo: POKI_ECHO_OK");
    await reportCI({
      ok: succeeded && runtimeVersion.startsWith("3.13.") && hostRoundTrip,
      runtime: runtimeVersion,
      hostRoundTrip,
      hostChecks,
      output: outputText,
      error: errorText,
    }, ci);
    isRunning = false;
    runButton.disabled = false;
    saveButton.disabled = false;
  }
}

runButton.addEventListener("click", () => runScript());
saveButton.addEventListener("click", async () => {
  try {
    await saveCurrentScript();
    showStatus("脚本已保存在本机 app 数据中");
  } catch (error) {
    showStatus(`保存失败：${error.message || error}`);
  }
});
clearButton.addEventListener("click", () => {
  outputText = "";
  output.textContent = "等待运行。";
});

(async () => {
  await loadSavedScript();
  if (isCI) {
    showStatus("CI 自动验证：正在启动 Pyodide 和示例脚本…");
    await runScript({ ci: true });
  }
})();
