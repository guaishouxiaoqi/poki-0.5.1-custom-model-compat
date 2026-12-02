# Poki 0.5.1 自定义模型兼容测试包

本包基于 Poki 官方仓库的 `app-0.5.1` 标签，针对自定义模型请求恢复 0.4.6 的客户端身份行为。

## 改动内容

- 在 `native/ios-app/Poki/Chat/PiLoop.swift` 中移除 0.5.1 新增的 `clientIdentity()`，并将 Agent 身份设为 `nil`。这样自定义模型请求不再附加 `Poki/<版本号>` User-Agent 和 Poki 来源归属信息。
- 删除对应的身份标识单元测试；其余 0.5.1 模型配置、请求路由及应用功能未做回退。

## 版本依据

- 新版基线：GitHub `app-0.5.1`，commit `72f47a2d02b2529fe0ddf2dadbd4e7bad50e5417`。
- 旧版对照：GitHub `app-0.4.6-beta.1`，commit `ad4c48ebae7abb6b29940c05e7ca66be7c018761`。
- 上述公开仓库内容可匿名读取，无需登录。
- 本仓库是独立的公开测试仓库，不是上游 fork；代码基于上游 `app-0.5.1` 标签。

## 验证与限制

`git diff --check` 已通过，源码中已不再调用 `clientIdentity()`。当前构建环境是 Linux，未安装 Swift 或 Xcode，因此无法运行 iOS 测试、编译或签名 IPA。此仓库提供的是源码工程，不是可直接安装的 iPhone 应用；如需安装测试版，需在能够安装项目所需 Xcode 的 macOS 环境中编译并签名。若当前 macOS 版本无法安装所需 Xcode，则需要改用兼容的 macOS 设备完成构建。
