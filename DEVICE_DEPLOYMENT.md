# 简记：装到 iPhone

更新日期：2026-12-09（Asia/Singapore）。只讲怎么从 Xcode 装到自己的 iPhone；装好后要检查什么，看 `PROGRESS.md` ②「真机验证清单」。

## 最重要的一条

手机上已经有简记时，**直接覆盖安装，不要先删 App**。删 App 会把账目、原文、账户一起删掉，找不回来（CSV 只有账本明细，不能完整恢复）。覆盖安装时要用同一个 Team、同一个应用标识 `com.personal.SimpleLedger`。

## 前提

- Xcode 能打开本项目（iOS 27.2 SDK），iPhone 系统不低于 iOS 27.2。只支持 iPhone。
- 在 Xcode 的 **Settings → Apple Accounts** 登录自己的 Apple Account。

## 步骤

1. 打开 `SimpleLedger.xcodeproj`，在 target 的 **Signing & Capabilities** 里选自己的 Team，保持 **Automatically manage signing**。
2. 用数据线连上 iPhone，解锁并信任这台电脑。第一次装时按 Xcode 提示在手机 **设置 → 隐私与安全性 → 开发者模式** 打开，重启后再确认一次。[Apple 说明](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device)
3. 运行目标选这台 iPhone，scheme 选 `SimpleLedger`。确认运行参数里没有 `-stage…` 或 `-skip-splash` 这类测试开关（它们只给自动测试用）。
4. 按 **⌘R**。签名出错时按 Xcode 的提示查账号、Team 和设备，**不要用删 App 来解决**。
5. 装好后从手机桌面图标打开一次，确认以前的记录都在，然后按 `PROGRESS.md` 的真机清单检查。

## 说明

- 这是开发签名安装，不是 App Store 或 TestFlight；免费账号装的 App 过一段时间要重新从 Xcode 装一次（同样覆盖安装，数据保留）。
- iOS 会缓存启动图和图标，覆盖安装后看到旧画面时重启手机即可，不要删 App。
- 模拟器上的测试结果不能代替真机：通知送达、后台转录、锁屏钥匙串都要在手机上看。
