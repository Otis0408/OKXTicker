import Foundation

struct Ticker {
    var last: Double
    var open24h: Double
    var direction: Int  // 相对上一笔成交：1 涨 / -1 跌 / 0 持平

    var changePct: Double {
        open24h > 0 ? (last - open24h) / open24h * 100 : 0
    }
}

final class TickerStore: NSObject, ObservableObject {
    @Published var tickers: [String: Ticker] = [:]
    @Published var symbols: [String]
    @Published var connected = false

    private var session: URLSession!
    private var task: URLSessionWebSocketTask?
    private var pingTimer: Timer?
    private var reconnectDelay: TimeInterval = 1
    private var reconnecting = false

    static let defaultSymbols = ["BTC-USDT", "ETH-USDT", "SOL-USDT"]

    override init() {
        symbols = UserDefaults.standard.stringArray(forKey: "symbols") ?? Self.defaultSymbols
        super.init()
        session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
    }

    func connect() {
        let urlStr = UserDefaults.standard.string(forKey: "wsURL")
            ?? "wss://ws.okx.com:8443/ws/v5/public"
        guard let url = URL(string: urlStr) else { return }
        let task = session.webSocketTask(with: url)
        self.task = task
        task.resume()
        listen(on: task)
    }

    func reconnectNow() {
        pingTimer?.invalidate()
        task?.cancel(with: .normalClosure, reason: nil)
        task = nil
        connected = false
        reconnectDelay = 1
        connect()
    }

    func setSymbols(_ syms: [String]) {
        symbols = syms
        UserDefaults.standard.set(syms, forKey: "symbols")
        tickers = [:]
        reconnectNow()
    }

    // MARK: - WebSocket

    private func listen(on task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            guard let self else { return }
            switch result {
            case .failure:
                self.scheduleReconnect()
            case .success(let message):
                switch message {
                case .string(let text):
                    self.handleText(text)
                case .data(let data):
                    if let text = String(data: data, encoding: .utf8) {
                        self.handleText(text)
                    }
                @unknown default:
                    break
                }
                self.listen(on: task)
            }
        }
    }

    private struct WSMessage: Decodable {
        struct Arg: Decodable {
            let channel: String
            let instId: String?
        }
        struct TickerData: Decodable {
            let instId: String
            let last: String
            let open24h: String
        }
        let arg: Arg?
        let event: String?
        let data: [TickerData]?
    }

    private func handleText(_ text: String) {
        if text == "pong" { return }
        guard let data = text.data(using: .utf8),
              let msg = try? JSONDecoder().decode(WSMessage.self, from: data),
              msg.arg?.channel == "tickers",
              let updates = msg.data else { return }

        DispatchQueue.main.async {
            for u in updates {
                guard let last = Double(u.last), let open = Double(u.open24h) else { continue }
                var dir = self.tickers[u.instId]?.direction ?? 0
                if let prev = self.tickers[u.instId]?.last {
                    if last > prev { dir = 1 } else if last < prev { dir = -1 }
                }
                self.tickers[u.instId] = Ticker(last: last, open24h: open, direction: dir)
            }
        }
    }

    private func subscribe() {
        let args = symbols.map { ["channel": "tickers", "instId": $0] }
        let payload: [String: Any] = ["op": "subscribe", "args": args]
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let str = String(data: data, encoding: .utf8) else { return }
        task?.send(.string(str)) { _ in }
    }

    private func startPing() {
        pingTimer?.invalidate()
        // OKX 要求 30 秒内有消息，否则断开
        pingTimer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
            self?.task?.send(.string("ping")) { _ in }
        }
    }

    private func scheduleReconnect() {
        DispatchQueue.main.async {
            guard !self.reconnecting else { return }
            self.reconnecting = true
            self.connected = false
            self.pingTimer?.invalidate()
            self.task?.cancel()
            self.task = nil
            let delay = self.reconnectDelay
            self.reconnectDelay = min(self.reconnectDelay * 2, 30)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                self.reconnecting = false
                self.connect()
            }
        }
    }

}

extension TickerStore: URLSessionWebSocketDelegate {
    func urlSession(_ session: URLSession,
                    webSocketTask: URLSessionWebSocketTask,
                    didOpenWithProtocol protocol: String?) {
        DispatchQueue.main.async {
            self.connected = true
            self.reconnectDelay = 1
            self.subscribe()
            self.startPing()
        }
    }

    func urlSession(_ session: URLSession,
                    webSocketTask: URLSessionWebSocketTask,
                    didCloseWith closeCode: URLSessionWebSocketTask.CloseCode,
                    reason: Data?) {
        scheduleReconnect()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    didCompleteWithError error: Error?) {
        if error != nil { scheduleReconnect() }
    }
}
