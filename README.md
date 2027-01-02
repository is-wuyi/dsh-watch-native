# DSHWatch

DSH（DeepSeek Harness）的原生 Apple Watch 客户端与 iPhone 伴生 App。界面按手表交互设计，不依赖 WebView；会话直接连接 DSH 的手机端原生 API。

> 0.4.0 工作台候选版：双端与模拟器已编译验证，新版真机体验待确认。见[功能、安装和验收](docs/watch-workbench.md)。任务树、长期目标与队列编辑需另外接入[受保护的主机模块](bridge/README.md)，未接入时保留可用功能。

<p align="center"><img src="docs/screenshots/iphone-login.png" width="260" alt="iPhone 伴生 App 登录界面（模拟器）"></p>

## 功能

- **iPhone 伴生 App**：服务器地址与访问密码登录、Keychain 保存 90 天令牌、WatchConnectivity 自动同步凭据、连接状态与最近会话概览、退出登录。
- **Watch 首页**：按工作区分组、置顶与最近排序、运行中状态、本地搜索、新建会话、下拉刷新。
- **聊天**：长轮询 + 断线重连、快照恢复、流式文本与思考过程、工具调用/结果折叠、查看完整内容、历史分页、停止生成、排队发送与执行中引导。
- **输入与图片**：系统键盘/听写、拍照或相册选图（最多 3 张，压缩为 JPEG 后随消息发送）、附件图片显示与全屏预览。
- **审批与提问**：审批卡片（允许一次 / 拒绝 / 取消）、问题卡片（单选 / 多选 / 自定义回答，必填校验）。
- **会话管理**：重命名、归档、模型与思考强度切换、当前模型标识。

## 目录

```
Shared/Source/     共享的 API 模型、TLS pinning 网络层、Keychain、WatchConnectivity
iOSApp/            iPhone 伴生 App（SwiftUI）
WatchApp/          watchOS App（SwiftUI）
Shared/Resources/  固定的服务器证书 server.cer
project.yml        XcodeGen 工程描述
.github/workflows/ GitHub Actions 构建与模拟器冒烟流程
```

## 构建

工程不提交 `.xcodeproj`，由 GitHub Actions 生成：

- `.github/workflows/ios.yml`：在 macOS runner 上生成工程，分别编译 iOS 与 watchOS target，打包未签名 `DSHWatch.ipa` 并上传 artifact。IPA 结构为 `Payload/DSHWatch.app` 与 `Payload/DSHWatch.app/Watch/DSHWatchWatch.app`。
- `.github/workflows/simulator.yml`：手动触发的模拟器编译（iOS 与 watchOS）及 iPhone 登录界面启动截图测试。独立 watchOS 场景由 `ios.yml` 的 `watch_screens` 选项在临时工程运行。

完整候选版在 macOS + Xcode 26.3 / watchOS 26.2 SDK + XcodeGen 上构建。模拟器采用独立工程和离线数据，无需安装真实伴生 App；设备包不包含模拟器样本。

```bash
xcodegen generate --spec project.yml
open DSHWatch.xcodeproj
```

最低系统：iOS 17.0 / watchOS 10.0。

## 登录与后端

App 默认连接 `https://193.134.209.37:3082`（现有 dsh-watch-ui 的 VPS HTTPS 代理）。登录不保存密码：App 调用 `/__dsh_app_login` 换取 90 天有效的 app token，之后以 `Authorization: Bearer` 调用 `/api/*`。令牌只存入设备 Keychain，并通过 WatchConnectivity 同步到手表；每次启动校验后直接进入会话首页。

网络层使用 `Shared/Resources/server.cer` 做服务器证书 pinning；若服务器证书轮换，需要同步更新该文件后重新构建。

## 安装

用 WatchBridge（免费 Apple ID）选择 CI 产出的未签名 IPA；WatchBridge 会重签 iPhone Host 与 `Watch/DSHWatchWatch.app`，并分别安装到 iPhone 和 Apple Watch。

## 开发说明

- 手表端所有会话操作都通过 `DSHClient` 调用原生 JSON API；不依赖旧 Web 前端。
- Watch app 使用单 target 现代 watchOS App 结构（无独立 WatchKit Extension），`WKCompanionAppBundleIdentifier` 为 `com.wuyi.dshwatch`。
- 待办：真机端到端验证（登录同步、长轮询、审批/提问、图片上传与模型切换）。
