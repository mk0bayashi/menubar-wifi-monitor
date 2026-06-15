import Cocoa
import CoreWLAN
import CoreLocation
import Darwin

// MARK: - ネットワークカウンタ取得 (64bit, sysctl NET_RT_IFLIST2)

func interfaceCounters(_ name: String) -> (rx: UInt64, tx: UInt64)? {
    var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
    var len = 0
    guard sysctl(&mib, 6, nil, &len, nil, 0) == 0, len > 0 else { return nil }
    var buf = [UInt8](repeating: 0, count: len)
    guard sysctl(&mib, 6, &buf, &len, nil, 0) == 0 else { return nil }

    var result: (UInt64, UInt64)? = nil
    buf.withUnsafeBytes { raw in
        guard let base = raw.baseAddress else { return }
        var offset = 0
        while offset < len {
            let hdr = base.advanced(by: offset).assumingMemoryBound(to: if_msghdr.self)
            let msgLen = Int(hdr.pointee.ifm_msglen)
            if msgLen <= 0 { break }
            if Int32(hdr.pointee.ifm_type) == RTM_IFINFO2 {
                let if2 = base.advanced(by: offset).assumingMemoryBound(to: if_msghdr2.self)
                let idx = UInt32(if2.pointee.ifm_index)
                var nameBuf = [CChar](repeating: 0, count: Int(IFNAMSIZ))
                if if_indextoname(idx, &nameBuf) != nil, String(cString: nameBuf) == name {
                    let d = if2.pointee.ifm_data
                    result = (d.ifi_ibytes, d.ifi_obytes)
                }
            }
            offset += msgLen
        }
    }
    return result
}

// MARK: - フォーマッタ

func formatRate(_ bytesPerSec: Double) -> String {
    let bits = bytesPerSec * 8
    let units = ["bps", "Kbps", "Mbps", "Gbps"]
    var v = bits
    var i = 0
    while v >= 1000 && i < units.count - 1 { v /= 1000; i += 1 }
    return String(format: v >= 100 ? "%.0f %@" : "%.1f %@", v, units[i])
}

func formatBytes(_ bytes: UInt64) -> String {
    let units = ["B", "KB", "MB", "GB", "TB"]
    var v = Double(bytes)
    var i = 0
    while v >= 1024 && i < units.count - 1 { v /= 1024; i += 1 }
    return String(format: v >= 100 || i == 0 ? "%.0f %@" : "%.2f %@", v, units[i])
}

// 短い速度表記 (メニューバー用)
func formatRateShort(_ bytesPerSec: Double) -> String {
    let units = ["B", "K", "M", "G"]
    var v = bytesPerSec
    var i = 0
    while v >= 1024 && i < units.count - 1 { v /= 1024; i += 1 }
    return String(format: v >= 100 || i == 0 ? "%.0f%@" : "%.1f%@", v, units[i])
}

// MARK: - メニューバーコントローラ

final class StatusController: NSObject, CLLocationManagerDelegate {
    let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let wifiClient = CWWiFiClient.shared()
    let locationManager = CLLocationManager()
    var timer: Timer?

    var lastRx: UInt64 = 0
    var lastTx: UInt64 = 0
    var lastTime = Date()
    var haveBaseline = false

    var sessionRxStart: UInt64 = 0
    var sessionTxStart: UInt64 = 0
    var haveSession = false
    var currentSSID: String? = nil    // 接続中SSID (変化検知用)

    let ssidItem = NSMenuItem(title: "WiFi: —", action: nil, keyEquivalent: "")
    let rssiItem = NSMenuItem(title: "電波強度: —", action: nil, keyEquivalent: "")
    let rateItem = NSMenuItem(title: "リンク速度: —", action: nil, keyEquivalent: "")
    let dlItem = NSMenuItem(title: "↓ —", action: nil, keyEquivalent: "")
    let ulItem = NSMenuItem(title: "↑ —", action: nil, keyEquivalent: "")
    let totalDlItem = NSMenuItem(title: "累計 ↓ —", action: nil, keyEquivalent: "")
    let totalUlItem = NSMenuItem(title: "累計 ↑ —", action: nil, keyEquivalent: "")

    override init() {
        super.init()
        buildMenu()
        if let button = statusItem.button {
            button.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            button.title = "WiFi …"
        }
        // SSID 取得には位置情報の許可が必要 (macOS の仕様)
        locationManager.delegate = self
        locationManager.requestWhenInUseAuthorization()

        timer = Timer.scheduledTimer(timeInterval: 2.0, target: self,
                                     selector: #selector(tick), userInfo: nil, repeats: true)
        RunLoop.main.add(timer!, forMode: .common)
        tick()
    }

    func buildMenu() {
        let menu = NSMenu()
        menu.addItem(ssidItem)
        menu.addItem(rssiItem)
        menu.addItem(rateItem)
        menu.addItem(.separator())
        menu.addItem(dlItem)
        menu.addItem(ulItem)
        menu.addItem(.separator())
        menu.addItem(totalDlItem)
        menu.addItem(totalUlItem)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "終了", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
        statusItem.menu = menu
    }

    func wifiInterfaceName() -> String {
        wifiClient.interface()?.interfaceName ?? "en0"
    }

    @objc func tick() {
        let iface = wifiInterfaceName()
        let now = Date()

        // 現在のSSIDを取得 (累計リセット判定に使う)
        let ssidNow = wifiClient.interface()?.ssid()

        // 通信速度 / 累計
        if let c = interfaceCounters(iface) {
            // SSIDが変わった or 初回 → 累計の基準をリセット
            // (ssidNow が取得できる場合のみ変化を判定。nilのときは維持)
            let ssidChanged = (ssidNow != nil && ssidNow != currentSSID)
            if !haveSession || ssidChanged {
                sessionRxStart = c.rx
                sessionTxStart = c.tx
                haveSession = true
                if ssidNow != nil { currentSSID = ssidNow }
            }
            if haveBaseline {
                let dt = now.timeIntervalSince(lastTime)
                if dt > 0 {
                    let dRx = c.rx >= lastRx ? Double(c.rx - lastRx) : 0
                    let dTx = c.tx >= lastTx ? Double(c.tx - lastTx) : 0
                    let rxRate = dRx / dt
                    let txRate = dTx / dt
                    if let button = statusItem.button {
                        button.title = "↓\(formatRateShort(rxRate)) ↑\(formatRateShort(txRate))"
                    }
                    dlItem.title = "↓ ダウンロード: \(formatRate(rxRate))"
                    ulItem.title = "↑ アップロード: \(formatRate(txRate))"
                }
            }
            lastRx = c.rx
            lastTx = c.tx
            lastTime = now
            haveBaseline = true

            let totalRx = c.rx >= sessionRxStart ? c.rx - sessionRxStart : 0
            let totalTx = c.tx >= sessionTxStart ? c.tx - sessionTxStart : 0
            totalDlItem.title = "累計 ↓ \(formatBytes(totalRx))"
            totalUlItem.title = "累計 ↑ \(formatBytes(totalTx))"
        } else {
            statusItem.button?.title = "WiFi —"
        }

        // WiFi 接続情報
        if let wif = wifiClient.interface() {
            if let ssid = wif.ssid() {
                ssidItem.title = "WiFi: \(ssid)"
            } else {
                ssidItem.title = "WiFi: (未接続 / 権限なし)"
            }
            let rssi = wif.rssiValue()
            ssidItem.title += ""
            rssiItem.title = rssi != 0 ? "電波強度: \(rssi) dBm \(signalBars(rssi))" : "電波強度: —"
            let tx = wif.transmitRate()
            rateItem.title = tx > 0 ? "リンク速度: \(String(format: "%.0f", tx)) Mbps" : "リンク速度: —"
        } else {
            ssidItem.title = "WiFi: 未接続"
            rssiItem.title = "電波強度: —"
            rateItem.title = "リンク速度: —"
        }
    }

    func signalBars(_ rssi: Int) -> String {
        // -50以上=強, -60=良, -70=可, それ以下=弱
        switch rssi {
        case (-55)...: return "▰▰▰▰"
        case (-65)...: return "▰▰▰▱"
        case (-75)...: return "▰▰▱▱"
        default: return "▰▱▱▱"
        }
    }
}

// MARK: - エントリポイント

let app = NSApplication.shared
app.setActivationPolicy(.accessory) // Dock に出さない常駐アプリ
let controller = StatusController()
app.run()
