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
const RUNTIME_LOAD_TIMEOUT_MS = 90_000;
const RUNTIME_PROGRESS_INTERVAL_MS = 5_000;
let runtimeStage = "等待启动";
let runtimeFetchObserverInstalled = false;

function showStatus(message) {
  status.textContent = message;
}

function setRuntimeStage(message) {
  runtimeStage = message;
  showStatus(message);
}

function runtimeResourceName(input) {
  try {
    const url = input instanceof Request ? input.url : String(input);
    return new URL(url, window.location.href).pathname.split("/").pop() || "(index)";
  } catch {
    return String(input);
  }
}

function installRuntimeFetchDiagnostics(indexURL) {
  if (runtimeFetchObserverInstalled || typeof window.fetch !== "function") return;
  runtimeFetchObserverInstalled = true;
  const originalFetch = window.fetch.bind(window);
  window.fetch = (input, init) => {
    const requestURL = input instanceof Request ? input.url : String(input);
    if (!requestURL.startsWith(indexURL)) return originalFetch(input, init);

    const name = runtimeResourceName(requestURL);
    const startedAt = Date.now();
    setRuntimeStage(`正在读取本地运行时资源：${name}`);
    appendOutput(`[Pyodide] 请求 ${name}\n`);
    return Promise.resolve()
      .then(() => originalFetch(input, init))
      .then((response) => {
        const contentType = response.headers?.get("content-type") || "未知 MIME";
        appendOutput(`[Pyodide] ${name}: HTTP ${response.status}, ${contentType}, ${Date.now() - startedAt} ms\n`);
        setRuntimeStage(response.ok
          ? `已读取 ${name}，继续初始化…`
          : `本地资源 ${name} 返回 HTTP ${response.status}`);
        return response;
      })
      .catch((error) => {
        appendOutput(`[Pyodide] ${name} 请求失败：${error?.message || error}\n`);
        throw error;
      });
  };
}

async function waitForRuntime(promise) {
  const startedAt = Date.now();
  let timeoutID;
  const timeout = new Promise((_, reject) => {
    timeoutID = setTimeout(() => {
      reject(new Error(
        `等待 Python 运行时超过 ${RUNTIME_LOAD_TIMEOUT_MS / 1000} 秒；最后阶段：${runtimeStage}。` +
        "本次运行已停止等待，请关闭并重新打开 POC；资源请求记录见下方输出。",
      ));
    }, RUNTIME_LOAD_TIMEOUT_MS);
  });
  const progressID = setInterval(() => {
    const elapsedSeconds = Math.floor((Date.now() - startedAt) / 1000);
    showStatus(`${runtimeStage}（已等待 ${elapsedSeconds} 秒）`);
  }, RUNTIME_PROGRESS_INTERVAL_MS);

  try {
    return await Promise.race([promise, timeout]);
  } finally {
    clearTimeout(timeoutID);
    clearInterval(progressID);
  }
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
  runtime.registerJsModule("screen_host", {
    capture: async () => JSON.stringify(await callNative("screen_capture")),
    recognize_text: async () => JSON.stringify(await callNative("screen_recognize_text")),
    ci_ocr_fixture: async () => JSON.stringify(await callNative("ci_ocr_fixture")),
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
  runtime.FS.writeFile(
    "/home/pyodide/screen.py",
    [
      "import base64",
      "import json",
      "import math",
      "from screen_host import capture as _capture, recognize_text as _recognize_text, ci_ocr_fixture as _run_ci_ocr_fixture",
      "def _validate_ocr_lines(lines):",
      "    if not isinstance(lines, list):",
      "        raise RuntimeError('The host returned invalid OCR lines.')",
      "    for line in lines:",
      "        if not isinstance(line, dict) or not isinstance(line.get('text'), str):",
      "            raise RuntimeError('The host returned an invalid OCR line.')",
      "        confidence = line.get('confidence')",
      "        if isinstance(confidence, bool) or not isinstance(confidence, (int, float)) or not math.isfinite(confidence) or not 0.0 <= confidence <= 1.0:",
      "            raise RuntimeError('The host returned an invalid OCR confidence.')",
      "        position = line.get('position')",
      "        if not isinstance(position, dict) or not all(key in position for key in ('x', 'y', 'width', 'height')):",
      "            raise RuntimeError('The host returned an invalid OCR position.')",
      "        for key in ('x', 'y', 'width', 'height'):",
      "            value = position[key]",
      "            if isinstance(value, bool) or not isinstance(value, (int, float)) or not math.isfinite(value) or not 0.0 <= value <= 1.0:",
      "                raise RuntimeError('The host returned an invalid OCR position.')",
      "        if position['x'] + position['width'] > 1.000001 or position['y'] + position['height'] > 1.000001:",
      "            raise RuntimeError('The host returned an out-of-bounds OCR position.')",
      "    return lines",
      "",
      "async def capture():",
      "    result = json.loads(await _capture())",
      "    if not result.get('available'):",
      "        raise RuntimeError(result.get('message', 'No user-authorized screen frame is available.'))",
      "    encoded = result.get('imageBase64')",
      "    if not isinstance(encoded, str) or result.get('mimeType') != 'image/jpeg':",
      "        raise RuntimeError('The host returned an invalid screen frame.')",
      "    width, height = int(result.get('width', 0)), int(result.get('height', 0))",
      "    if width <= 0 or height <= 0:",
      "        raise RuntimeError('The host returned invalid screen dimensions.')",
      "    try:",
      "        image = base64.b64decode(encoded, validate=True)",
      "    except Exception as exc:",
      "        raise RuntimeError('The host returned invalid JPEG data.') from exc",
      "    if not image:",
      "        raise RuntimeError('The host returned an empty screen frame.')",
      "    return {'image': image, 'width': width, 'height': height, 'mime_type': 'image/jpeg'}",
      "async def recognize_text():",
      "    result = json.loads(await _recognize_text())",
      "    if not result.get('available'):",
      "        raise RuntimeError(result.get('message', 'No user-authorized screen frame is available.'))",
      "    lines = result.get('lines')",
      "    return _validate_ocr_lines(lines)",
      "async def _ci_ocr_fixture():",
      "    result = json.loads(await _run_ci_ocr_fixture())",
      "    lines = result.get('lines')",
      "    try:",
      "        return _validate_ocr_lines(lines)",
      "    except RuntimeError as exc:",
      "        raise RuntimeError('The host returned an invalid in-memory OCR fixture result.') from exc",
      "",
    ].join("\n"),
  );
  runtime.runPython("import sys; sys.path.insert(0, '/home/pyodide')");
}

async function ensureRuntime() {
  if (pyodide) return pyodide;
  if (runtimePromise) return runtimePromise;

  runtimePromise = (async () => {
    setRuntimeStage("正在检查本地 Pyodide loader…");
    if (typeof window.loadPyodide !== "function") {
      throw new Error("Pyodide loader 未能从本地资源加载");
    }
    const indexURL = new URL("./runtime/", window.location.href).href;
    installRuntimeFetchDiagnostics(indexURL);
    setRuntimeStage("正在加载 Pyodide WASM 和 Python 标准库…");
    const runtime = await window.loadPyodide({ indexURL });
    setRuntimeStage("运行时已启动，正在注册本机宿主接口…");
    runtime.setStdout({ batched: appendPythonLine });
    runtime.setStderr({ batched: appendPythonLine });
    installPythonHostModule(runtime);
    pyodide = runtime;
    setRuntimeStage(`Python ${await runtime.runPythonAsync("import sys; sys.version.split()[0]")} 已就绪`);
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
    const runtime = await waitForRuntime(ensureRuntime());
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
      && hostChecks.screen_capture === true
      && hostChecks.screen_ocr_no_frame === true
      && hostChecks.vision_ocr_fixture === true
      && hostChecks.vision_ocr_position === true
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
