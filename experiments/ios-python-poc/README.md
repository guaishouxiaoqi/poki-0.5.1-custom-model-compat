# Poki 独立 Pyodide iOS POC

这是一个与 Poki 主 app 分开的 iOS 实验 app，用来验证“用户可编辑 Python → iPhone 本地 Pyodide → 明确白名单宿主 API”的最小路径。它不依赖或修改 Poki 的生产 app target、主功能、后台服务、权限、数据或产品行为。

## 当前功能

- 在本地 Pyodide 0.29.3（Python 3.13 系列）中运行可编辑脚本；运行时随 app 打包，不访问 CDN。
- 通过 `poki` Python 模块提供 POC 自身的 `get_info()`、`echo(text)` 和 `log(text)` 方法。
- 增加独立的只读 Python 模块 `screen`：`await screen.capture()` 返回最近一张用户授权采集的画面，结构为：

  ```python
  {
      "image": b"...JPEG bytes...",
      "width": 1179,
      "height": 2556,
      "mime_type": "image/jpeg",
  }
  ```

  没有可用的用户授权帧时会抛出 `RuntimeError`。它不会替用户启动共享，也不提供停止共享、OCR、触屏或其他自动化方法。
- 原生 **开始屏幕共享** 按钮会打开 Apple 的系统全屏共享选择器。只有用户确认共享后才启动 ScreenCaptureKit。用户切换到其他 app 时，本 POC 在后台每秒最多接收一帧；返回后 Python 可读取最近一帧。停止共享会清空内存中的帧。
- 单帧 JPEG 最大 8 MiB；画面只保存在进程内存，不写入文件、数据库或脚本设置，不采集音频，也不通过网络发送。

屏幕共享需要 iOS 27 或更新版本；Pyodide 本身仍以 iOS 17 为最低部署目标，较早系统上的脚本可运行，但屏幕共享控件会提示不可用。使用本 POC 时不要运行来源不明的 Python 脚本。

## 使用示例

```python
import screen

try:
    frame = await screen.capture()
    print(frame["width"], frame["height"], len(frame["image"]))
    # frame["image"] 是 JPEG bytes；POC 不附带图像识别或自动化功能。
except RuntimeError as exc:
    print(f"屏幕帧暂不可用：{exc}")
```

实际操作顺序：在 POC 原生界面点 **开始屏幕共享**，在 Apple 系统窗口选整个屏幕并确认；切到一个无敏感内容的测试 app 并停留片刻，再回 POC 运行脚本。点击 **停止并清除** 后，`screen.capture()` 不再返回旧画面。

## 与 Poki/AScript 的边界

host 返回的是“Poki Python POC”自身的信息，不是真实 Poki 主 app 的状态，也没有接入 Poki 生产能力。屏幕帧仅从用户明确授权的系统共享流读取，不通过共享生产数据、私有 URL scheme 或修改主 app 行为绕过边界。

用户提供的 [AScript 示例项目](https://github.com/wei6718189/qishuiAScriptProject) 运行在 AScript App 与 WebDriverAgent 连接上，调用 `ascript.ios.*` 做外部设备自动化。它不是 Pyodide 的内置 Python API；本 POC 不复制广告/点击流程，也不提供 WDA、OCR、触屏、启动其他 app 等接口。

## 运行边界与隐私说明

- 系统选择器需要用户亲自开始并确认共享整个屏幕；屏幕流不含音频。只有 POC app 在后台时才接受样本，频率上限为每秒一帧。
- 只保留最近一帧 JPEG 于内存，单帧上限 8 MiB；停止/取消共享会清除该帧。没有录制文件、持久截图、上传或捕获画面的日志。
- 画面使用 Swift→WebKit 消息桥接传入 Pyodide；Python 收到 JPEG `bytes` 与像素尺寸。页面内容策略只允许本地 POC origin；截图本身没有联网接口。
- Pyodide 使用 WebAssembly；这里只打包核心运行时和 Python 标准库，未打包 SciPy/NumPy 等额外 wheel，也未提供 pip 下载流程。
- 这不是面向不可信代码的安全沙箱：Python 可通过 Pyodide 的 JS interop 访问 WebView JavaScript 可见面。不要执行来源不明的脚本，也不要承载密钥或敏感数据。
- Python 在 WebView 主线程运行；长时间计算可能让界面卡住。此版本没有强制中断或资源配额，不适合后台执行。

## 构建与验证

要求：macOS、Xcode 27 或更新版本、XcodeGen。工程最低部署目标是 iOS 17.0（iPhone arm64）；ScreenCaptureKit 的用户授权全屏采集仅在 iOS 27+ 可用。

```sh
brew install xcodegen
./scripts/build.sh simulator
./scripts/simulator-test.sh
./scripts/build.sh device
```

`build.sh device` 生成标准未签名的 `out/PokiPythonPOC-unsigned.ipa` 和 SHA-256；用户自行签名安装，不生成 SideStore 包。

`simulator-test.sh` 自动运行 Pyodide 示例，检查 Python 版本、原有 host 往返，以及在没有用户授权帧时 `screen.capture()` 会安全拒绝。当前 Xcode iOS Simulator SDK 不提供 `ScreenCaptureKit` 模块，因此 simulator 构建会省略原生共享控件；这项测试不启动共享选择器，也不能证明苹果系统授权、跨 app 画面交付或后台行为。

实体 iPhone 验证需在 iOS 27+ 上自行签名安装：手动开始并批准系统全屏共享、切换到无敏感内容的测试 app、停留数秒、返回 POC 运行示例并确认有 JPEG bytes 和正确尺寸，然后停止共享并确认帧已清除。未完成这项手动测试前，不应声称已在实体设备验证捕获链路。当前 Linux 沙盒不能运行 Xcode、模拟器或控制实体 iPhone。

## 参考

- [Apple ScreenCaptureKit 文档](https://developer.apple.com/documentation/screencapturekit)：屏幕捕获授权用途说明。
- [Apple iOS ScreenCaptureKit 示例](https://developer.apple.com/documentation/screencapturekit/capturing-screen-content-on-ios)：iOS 系统共享选择器与后台全屏采集路径。
- [Apple SCContentSharingPicker](https://developer.apple.com/documentation/screencapturekit/sccontentsharingpicker)：系统共享选择器。
- [Apple SCStreamOutput](https://developer.apple.com/documentation/screencapturekit/scstreamoutput)：画面样本回调。
- [Pyodide 0.29.3：下载和离线部署](https://pyodide.org/en/0.29.3/usage/downloading-and-deploying.html)：本地 JS/WASM/stdlib/lock 文件。
- [Pyodide 0.29.3：支持浏览器](https://pyodide.org/en/0.29.3/usage/index.html)：Safari 16.4 测试基线。
- [Pyodide iOS Safari issue #5428](https://github.com/pyodide/pyodide/issues/5428) 与 [修复 PR #5445](https://github.com/pyodide/pyodide/pull/5445)：iOS WASM-GC 兼容性历史问题。
- [Pyodide 许可证](https://github.com/pyodide/pyodide/blob/0.29.3/LICENSE)：MPL 2.0。
