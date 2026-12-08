# Poki 独立 Pyodide iOS POC

这是一个与 Poki 主 app 分开的 iOS 测试 app，用来验证“用户可编辑 Python → iPhone 本地运行时 → 明确白名单宿主 API”的最小路径。它不依赖或修改 Poki 的生产 app target、主功能、后台服务、权限、数据和产品行为。

## 当前做什么

- 在 iPhone 上显示可编辑的 Python 文本框，并把脚本保存到该 POC app 自己的 `UserDefaults`。
- 将 Pyodide 0.29.3（Python 3.13 系列）核心文件随 app 一起打包；运行时按用户点击“运行脚本”时初始化，不访问 CDN。
- 通过 `poki` Python 模块向 Swift host 开放三个固定方法：
  - `await poki.get_info()`：返回 POC host 版本、模式和 iOS 版本。
  - `await poki.echo(text)`：回传不超过 256 字节的文本，验证 Python→JS→Swift→Python 往返。
  - `await poki.log(text)`：把短日志写到宿主进程日志。
- 脚本长度上限 20,000 字符；宿主请求采用 `WKScriptMessageHandlerWithReply` 并由 Swift 端再次按方法白名单校验。

示例：

```python
import poki

async def main():
    info = await poki.get_info()
    print(info["host"])
    print(await poki.echo("hello from Python"))

await main()
```

## 与 Poki/AScript 的边界

当前 host 返回的是“Poki Python POC”自身的信息，不是真实 Poki 主 app 的状态，也没有接入 Poki 生产能力。要验证真实跨 app 通信，后续必须由 Poki 明确提供一个 opt-in、版本化的 bridge；这个 POC 不会通过共享生产数据、私有 URL scheme 或修改主 app 行为绕过该边界。

用户提供的 [AScript 示例项目](https://github.com/wei6718189/qishuiAScriptProject) 运行在 AScript App 与 WebDriverAgent 连接上，调用 `ascript.ios.*` 做外部设备自动化。它不是 Pyodide 的内置 Python API，本 POC 不复制其广告/点击流程，也不提供 WDA、OCR、触屏、启动其他 app 等接口。

## 运行边界与安全说明

- Pyodide 使用 WebAssembly；这里只打包核心运行时和 Python 标准库，未打包 SciPy/NumPy 等额外 wheel，也未提供 pip 下载流程。
- 页面 CSP 只允许本地 POC origin 的连接；没有向脚本开放网络、文件系统、设备自动化、相机、麦克风或 Poki 生产数据接口。
- 这不是面向不可信代码的安全沙箱：Python 可通过 Pyodide 的 JS interop 访问 WebView JavaScript 可见面。POC 不应执行来源不明的脚本，不应承载密钥或敏感数据。
- Python 在 WebView 主线程运行；长时间计算可能让界面卡住。此版本没有强制中断/资源配额，也不适合后台执行。
- 模拟器通过不等于真机通过。必须在用户签名安装后，于实体 iPhone 验证 Pyodide 启动、编辑保存和宿主往返。Pyodide 上游报告过 iOS Safari 上 WASM-GC 崩溃；修复已合入上游，仍需要覆盖目标 iOS 版本的实机测试。

## 构建与验证

要求：macOS、Xcode 16.4 或更新版本、XcodeGen、联网下载一次 Pyodide 0.29.3 release core 文件。工程最低部署目标 iOS 17.0（iPhone arm64）。Pyodide 官方浏览器文档列出的 Safari 测试基线为 16.4；此 app 选择 iOS 17 作为保守最低目标。

```sh
brew install xcodegen
./scripts/build.sh simulator
./scripts/simulator-test.sh
./scripts/build.sh device
```

`build.sh device` 生成 `out/PokiPythonPOC-unsigned.ipa` 和 SHA-256。IPA 不含签名/描述文件，由用户自行签名安装；不生成 SideStore 包。真机本地构建需在 Xcode 中提供有效签名后安装运行；该自动构建只用于交付标准未签名 IPA。

`simulator-test.sh` 会在 iOS Simulator 自动打开 POC，执行默认用户脚本，并分别核对 Python 版本、`get_info`、`echo` 和 `log` 宿主响应，写出 `build/simulator-receipt.json`。仓库工作流 `.github/workflows/ios-pyodide-poc.yml` 会分别执行模拟器验证和 arm64 iPhone 未签名构建。

## 参考来源

- [Pyodide 0.29.3：下载和离线部署](https://pyodide.org/en/0.29.3/usage/downloading-and-deploying.html)：core 所需的 JS/WASM/stdlib/lock 文件、WASM MIME 类型。
- [Pyodide 0.29.3：使用与支持浏览器](https://pyodide.org/en/0.29.3/usage/index.html)：Safari 16.4 测试基线。
- [Pyodide iOS Safari issue #5428](https://github.com/pyodide/pyodide/issues/5428) 与 [修复 PR #5445](https://github.com/pyodide/pyodide/pull/5445)：iOS 18.3.1 的 WASM-GC 问题与规避补丁。
- [Pyodide 许可证](https://github.com/pyodide/pyodide/blob/0.29.3/LICENSE)：MPL 2.0。构建时会把完整许可证拷入 app 的 `Web/runtime/` 资源目录。
