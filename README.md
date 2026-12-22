# DSHWatch

Native iPhone companion + watchOS client for DeepSeek Harness, built without a local Mac via GitHub Actions and installed with WatchBridge.

- Apple Watch app: SwiftUI native DSH client (home, chat, streaming, thinking/tool cards, approvals/questions, models, history, images).
- iPhone companion: login/token onboarding, WatchConnectivity sync, connection status.
- Backend: the existing `dsh-watch-ui` native JSON API behind the VPS HTTPS proxy, with bearer app-token auth.

## Build

`project.yml` is an XcodeGen spec. CI generates `DSHWatch.xcodeproj`, builds unsigned iOS and watchOS apps, and packages `DSHWatch.ipa` with `Watch/DSHWatchWatch.app` embedded.

## Install

Load the IPA in WatchBridge (free Apple ID), which re-signs both the iPhone host and the Watch companion app.
