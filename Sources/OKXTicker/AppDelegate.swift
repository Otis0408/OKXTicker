import AppKit
import Combine

final class AppDelegate: NSObject, NSApplicationDelegate {
    private enum DisplayMode {
        case market
        case assets
    }

    private var statusItem: NSStatusItem!
    private let rollingView = RollingStatusView(frame: .zero)
    private let store = TickerStore()
    private let accountStore = AccountStore()
    private var cancellables = Set<AnyCancellable>()

    private let menu = NSMenu()
    private var statusRow: NSMenuItem!
    private var coinRows: [String: NSMenuItem] = [:]
    private var assetTotalRow: NSMenuItem?
    private var assetPnlRow: NSMenuItem?

    private var currentMode: DisplayMode = .market
    private var rotateTimer: Timer?

    // 子菜单里的可选币种（对 USDT 现货）
    static let coinChoices = [
        "BTC", "ETH", "SOL", "BNB", "XRP", "DOGE", "ADA", "AVAX",
        "LINK", "LTC", "DOT", "TON", "TRX", "SUI", "UNI", "APT",
        "ARB", "OP", "FIL", "PEPE", "SHIB", "OKB",
    ]

    static let rotateChoices: [(String, Double)] = [
        ("不轮换", 0), ("3 秒", 3), ("5 秒", 5), ("10 秒", 10),
    ]

    private var rotateInterval: Double {
        UserDefaults.standard.object(forKey: "rotateInterval") as? Double ?? 5
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.title = ""
            rollingView.frame = button.bounds
            rollingView.autoresizingMask = [.width, .height]
            button.addSubview(rollingView)
        }
        rollingView.onAnimationEnd = { [weak self] in
            self?.setStatus(animated: false)
        }
        rebuildMenu(symbols: store.symbols)
        statusItem.menu = menu
        setStatus(animated: false)

        store.$tickers
            .throttle(for: .seconds(1), scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &cancellables)

        store.$connected
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &cancellables)

        store.$symbols
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] syms in
                self?.rebuildMenu(symbols: syms)
                self?.refresh()
            }
            .store(in: &cancellables)

        accountStore.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &cancellables)

        store.connect()
        accountStore.start()
        restartRotation()
    }

    // MARK: - 菜单

    private func rebuildMenu(symbols: [String]) {
        menu.removeAllItems()
        coinRows = [:]

        statusRow = NSMenuItem(title: "OKX · 连接中…", action: nil, keyEquivalent: "")
        menu.addItem(statusRow)
        menu.addItem(.separator())

        for sym in symbols {
            let item = NSMenuItem(title: sym, action: #selector(openCoinPage(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = sym
            item.toolTip = "在 OKX 打开 \(sym)"
            coinRows[sym] = item
            menu.addItem(item)
        }
        menu.addItem(.separator())

        if accountStore.isConfigured {
            let totalItem = NSMenuItem(title: "总资产 加载中…", action: nil, keyEquivalent: "")
            let pnlItem = NSMenuItem(title: "今日收益 --", action: nil, keyEquivalent: "")
            assetTotalRow = totalItem
            assetPnlRow = pnlItem
            menu.addItem(totalItem)
            menu.addItem(pnlItem)
        } else {
            assetTotalRow = nil
            assetPnlRow = nil
            menu.addItem(NSMenuItem(title: "未配置 API（资产不可见）", action: nil, keyEquivalent: ""))
        }
        menu.addItem(.separator())

        let pick = NSMenuItem(title: "选择币种", action: nil, keyEquivalent: "")
        let coinSubmenu = NSMenu()
        var instIds = Self.coinChoices.map { "\($0)-USDT" }
        for s in symbols where !instIds.contains(s) { instIds.append(s) }
        for inst in instIds {
            let title = inst.hasSuffix("-USDT")
                ? String(inst.dropLast("-USDT".count))
                : inst
            let item = NSMenuItem(title: title, action: #selector(toggleCoin(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = inst
            item.state = symbols.contains(inst) ? .on : .off
            coinSubmenu.addItem(item)
        }
        pick.submenu = coinSubmenu
        menu.addItem(pick)

        let rotate = NSMenuItem(title: "轮换间隔", action: nil, keyEquivalent: "")
        let rotateSubmenu = NSMenu()
        for (title, value) in Self.rotateChoices {
            let item = NSMenuItem(title: title, action: #selector(pickRotateInterval(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = value
            item.state = rotateInterval == value ? .on : .off
            rotateSubmenu.addItem(item)
        }
        rotate.submenu = rotateSubmenu
        menu.addItem(rotate)

        let api = NSMenuItem(title: "配置 OKX API…", action: #selector(configureAPI(_:)), keyEquivalent: "")
        api.target = self
        menu.addItem(api)

        let reconnect = NSMenuItem(title: "重新连接", action: #selector(reconnect(_:)), keyEquivalent: "r")
        reconnect.target = self
        menu.addItem(reconnect)
        menu.addItem(.separator())

        menu.addItem(NSMenuItem(title: "退出", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    @objc private func toggleCoin(_ sender: NSMenuItem) {
        guard let inst = sender.representedObject as? String else { return }
        var syms = store.symbols
        if let idx = syms.firstIndex(of: inst) {
            guard syms.count > 1 else { NSSound.beep(); return }
            syms.remove(at: idx)
        } else {
            syms.append(inst)
        }
        store.setSymbols(syms)
    }

    @objc private func pickRotateInterval(_ sender: NSMenuItem) {
        let value = sender.representedObject as? Double ?? 5
        UserDefaults.standard.set(value, forKey: "rotateInterval")
        restartRotation()
        rebuildMenu(symbols: store.symbols)
        refresh()
    }

    @objc private func openCoinPage(_ sender: NSMenuItem) {
        guard let inst = sender.representedObject as? String,
              let url = URL(string: "https://www.okx.com/trade-spot/\(inst.lowercased())") else { return }
        NSWorkspace.shared.open(url)
    }

    @objc private func reconnect(_ sender: NSMenuItem) {
        store.reconnectNow()
        accountStore.fetchNow()
    }

    // MARK: - API 配置

    @objc private func configureAPI(_ sender: NSMenuItem) {
        let alert = NSAlert()
        alert.messageText = "配置 OKX API"
        alert.informativeText = "请使用只读权限的 API Key（创建时只勾选「读取」，不要给交易/提币权限）。密钥仅保存在本机钥匙串。"

        let container = NSView(frame: NSRect(x: 0, y: 0, width: 360, height: 92))
        let keyField = NSTextField(frame: NSRect(x: 92, y: 64, width: 260, height: 24))
        let secretField = NSSecureTextField(frame: NSRect(x: 92, y: 34, width: 260, height: 24))
        let passField = NSSecureTextField(frame: NSRect(x: 92, y: 4, width: 260, height: 24))
        let labels = [("API Key", 68.0), ("Secret", 38.0), ("Passphrase", 8.0)].map { text, y in
            let l = NSTextField(labelWithString: text)
            l.frame = NSRect(x: 0, y: y, width: 86, height: 18)
            l.alignment = .right
            return l
        }
        if let creds = accountStore.credentials {
            keyField.stringValue = creds.apiKey
            secretField.stringValue = creds.secretKey
            passField.stringValue = creds.passphrase
        }
        labels.forEach(container.addSubview)
        [keyField, secretField, passField].forEach(container.addSubview)
        alert.accessoryView = container
        alert.window.initialFirstResponder = keyField

        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "清除配置")

        NSApp.activate(ignoringOtherApps: true)
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            let key = keyField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let secret = secretField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let pass = passField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty, !secret.isEmpty, !pass.isEmpty else { NSSound.beep(); return }
            accountStore.saveCredentials(OKXCredentials(apiKey: key, secretKey: secret, passphrase: pass))
        case .alertThirdButtonReturn:
            accountStore.clearCredentials()
        default:
            return
        }
        rebuildMenu(symbols: store.symbols)
        refresh()
    }

    // MARK: - 轮换

    private func restartRotation() {
        rotateTimer?.invalidate()
        rotateTimer = nil
        let interval = rotateInterval
        guard interval > 0 else {
            currentMode = .market
            setStatus(animated: false)
            return
        }
        rotateTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            self?.rotateTick()
        }
    }

    private func rotateTick() {
        if assetsTitle() == nil {
            if currentMode != .market {
                currentMode = .market
                setStatus(animated: true)
            }
            return
        }
        currentMode = currentMode == .market ? .assets : .market
        setStatus(animated: true)
    }

    // MARK: - 刷新显示

    private func refresh() {
        statusRow.title = store.connected ? "OKX · 已连接" : "OKX · 连接中…"
        for (sym, item) in coinRows {
            item.attributedTitle = rowTitle(sym)
        }
        refreshAssetRows()
        setStatus(animated: false)
    }

    private func setStatus(animated: Bool) {
        // 滚动期间不打断动画，结束后 onAnimationEnd 会用最新数据重绘
        guard !rollingView.isAnimating else { return }
        let market = marketTitle()
        let assets = assetsTitle()
        let content = currentMode == .assets ? (assets ?? market) : market
        if !animated {
            // 宽度固定取两种内容的最大值：轮换时状态栏项不产生水平位移，滚动才是纯垂直的。
            // 滚动开始的瞬间绝不调宽度（哪怕数据变了导致所需宽度变化），
            // 等滚动结束 onAnimationEnd 重绘时再校正，避免横移和滚动叠加成斜向运动。
            var width = ceil(market.size().width)
            if let assets {
                width = max(width, ceil(assets.size().width))
            }
            statusItem.length = width + 12
        }
        rollingView.setContent(content, animated: animated)
    }

    private func refreshAssetRows() {
        guard let totalRow = assetTotalRow, let pnlRow = assetPnlRow else { return }
        let font = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
        if let total = accountStore.totalUSD {
            totalRow.attributedTitle = NSAttributedString(
                string: "总资产     " + Format.usd(total),
                attributes: [.font: font, .foregroundColor: NSColor.labelColor])
            if let pnl = accountStore.todayPnl {
                let sign = pnl >= 0 ? "+" : "-"
                var text = "今日收益   \(sign)\(Format.usd(abs(pnl)))"
                if let pct = accountStore.todayPnlPct {
                    text += String(format: " (%+.2f%%)", pct)
                }
                pnlRow.attributedTitle = NSAttributedString(
                    string: text,
                    attributes: [.font: font,
                                 .foregroundColor: pnl >= 0 ? NSColor.systemGreen : NSColor.systemRed])
            } else {
                pnlRow.attributedTitle = nil
                pnlRow.title = "今日收益 --"
            }
            totalRow.toolTip = nil
        } else if let err = accountStore.lastError {
            totalRow.attributedTitle = nil
            totalRow.title = "总资产 获取失败"
            totalRow.toolTip = err
            pnlRow.attributedTitle = nil
            pnlRow.title = "今日收益 --"
        }
    }

    private func marketTitle() -> NSAttributedString {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        let result = NSMutableAttributedString()
        for sym in store.symbols {
            guard let t = store.tickers[sym] else { continue }
            if result.length > 0 {
                result.append(NSAttributedString(string: "  ", attributes: [.font: font]))
            }
            let base = sym.split(separator: "-").first.map(String.init) ?? sym
            result.append(NSAttributedString(
                string: base + " ",
                attributes: [.font: font, .foregroundColor: NSColor.labelColor]))
            let color: NSColor = t.changePct >= 0 ? .systemGreen : .systemRed
            let arrow = t.changePct >= 0 ? "▴" : "▾"
            result.append(NSAttributedString(
                string: Format.compactPrice(t.last) + arrow,
                attributes: [.font: font, .foregroundColor: color]))
        }
        if result.length == 0 {
            return NSAttributedString(
                string: store.connected ? "OKX" : "OKX …",
                attributes: [.font: font, .foregroundColor: NSColor.labelColor])
        }
        return result
    }

    private func assetsTitle() -> NSAttributedString? {
        guard let total = accountStore.totalUSD else { return nil }
        let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        let result = NSMutableAttributedString()
        result.append(NSAttributedString(
            string: "资产 " + Format.usd(total, compact: true),
            attributes: [.font: font, .foregroundColor: NSColor.labelColor]))
        if let pnl = accountStore.todayPnl {
            let sign = pnl >= 0 ? "+" : "-"
            result.append(NSAttributedString(
                string: "  今日\(sign)\(Format.usd(abs(pnl), compact: true))",
                attributes: [.font: font,
                             .foregroundColor: pnl >= 0 ? NSColor.systemGreen : NSColor.systemRed]))
        }
        return result
    }

    private func rowTitle(_ sym: String) -> NSAttributedString {
        let font = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
        let t = store.tickers[sym]
        let name = sym.count < 11
            ? sym.padding(toLength: 11, withPad: " ", startingAt: 0)
            : sym + " "
        let price = t.map { Format.price($0.last) } ?? "--"
        let chg = t.map { String(format: "%+.2f%%", $0.changePct) } ?? ""

        let priceColor: NSColor = {
            guard let t else { return .secondaryLabelColor }
            if t.direction > 0 { return .systemGreen }
            if t.direction < 0 { return .systemRed }
            return .labelColor
        }()
        let chgColor: NSColor = (t?.changePct ?? 0) >= 0 ? .systemGreen : .systemRed

        let s = NSMutableAttributedString()
        s.append(NSAttributedString(string: name,
                                    attributes: [.font: font, .foregroundColor: NSColor.labelColor]))
        s.append(NSAttributedString(string: pad(price, 11),
                                    attributes: [.font: font, .foregroundColor: priceColor]))
        s.append(NSAttributedString(string: pad(chg, 9),
                                    attributes: [.font: font, .foregroundColor: chgColor]))
        return s
    }

    private func pad(_ s: String, _ width: Int) -> String {
        s.count >= width ? " " + s : String(repeating: " ", count: width - s.count) + s
    }
}
