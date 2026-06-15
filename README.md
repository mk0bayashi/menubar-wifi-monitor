# menubar-wifi-monitor

macOS のメニューバーに WiFi の通信状況を表示する、軽量な常駐アプリです。Swift ネイティブ実装で外部ライブラリへの依存はありません。

![menu screenshot](docs/screenshot.png)

## 機能

- **リアルタイム通信速度** — 現在の下り/上り速度をメニューバーに表示（2秒ごとに更新）
- **WiFi 接続情報** — SSID / 電波強度 (RSSI) / リンク速度
- **累計データ量** — 下り/上りの累積転送量（接続中の SSID 単位）
- **SSID 切替で自動リセット** — 別のネットワークに接続し直すと累計をリセット
- Dock に出ない常駐アプリ（メニューバーのみ）

## 動作環境

- macOS 13 (Ventura) 以降
- ビルドには Xcode Command Line Tools（`swiftc`）が必要

## ビルド

```bash
git clone https://github.com/mk0bayashi/menubar-wifi-monitor.git
cd menubar-wifi-monitor
./build.sh
open WiFiMonitor.app
```

`build.sh` が `swiftc` でコンパイルし、`WiFiMonitor.app` バンドルを生成して ad-hoc 署名します。

## SSID 表示について

macOS の仕様上、SSID 名の取得には**位置情報の許可**が必要です。初回起動時の許可ダイアログで「許可」してください。未許可の場合、速度・電波強度・リンク速度は表示されますが、SSID 名と「SSID 切替時の自動リセット」は機能しません。

## ログイン時に自動起動する

`~/Library/LaunchAgents/local.wifimonitor.plist` を作成して登録します（パスは実際の設置場所に合わせてください）。

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>local.wifimonitor</string>
    <key>ProgramArguments</key>
    <array>
        <string>/Applications/WiFiMonitor.app/Contents/MacOS/WiFiMonitor</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <false/>
    <key>ProcessType</key>
    <string>Interactive</string>
</dict>
</plist>
```

```bash
launchctl load -w ~/Library/LaunchAgents/local.wifimonitor.plist   # 有効化
launchctl unload -w ~/Library/LaunchAgents/local.wifimonitor.plist # 無効化
```

## 仕組み

- 通信量は `sysctl(NET_RT_IFLIST2)` で WiFi インターフェース (en0) の 64bit バイトカウンタを取得し、その増分から速度・累計を算出します。
- WiFi 情報は CoreWLAN (`CWWiFiClient`) を利用します。

## ライセンス

[MIT](LICENSE)
