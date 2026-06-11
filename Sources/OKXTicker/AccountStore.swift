import CryptoKit
import Foundation

struct OKXCredentials: Codable {
    var apiKey: String
    var secretKey: String
    var passphrase: String
}

/// 通过 OKX 私有 REST API 拉取账户总资产，并以「当天首次取到的资产」为基线计算今日收益。
final class AccountStore: ObservableObject {
    @Published private(set) var totalUSD: Double?
    @Published private(set) var todayPnl: Double?
    @Published private(set) var todayPnlPct: Double?
    @Published private(set) var lastError: String?

    private(set) var credentials: OKXCredentials?
    private var timer: Timer?
    private let session = URLSession(configuration: .ephemeral)
    private let restBase = UserDefaults.standard.string(forKey: "restURL") ?? "https://www.okx.com"

    var isConfigured: Bool { credentials != nil }

    init() {
        if let data = Keychain.load(account: "api") {
            credentials = try? JSONDecoder().decode(OKXCredentials.self, from: data)
        }
    }

    func saveCredentials(_ c: OKXCredentials) {
        credentials = c
        if let data = try? JSONEncoder().encode(c) {
            Keychain.save(data, account: "api")
        }
        totalUSD = nil
        todayPnl = nil
        todayPnlPct = nil
        lastError = nil
        start()
    }

    func clearCredentials() {
        stop()
        credentials = nil
        Keychain.delete(account: "api")
        totalUSD = nil
        todayPnl = nil
        todayPnlPct = nil
        lastError = nil
    }

    func start() {
        stop()
        guard credentials != nil else { return }
        fetchNow()
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            self?.fetchNow()
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func fetchNow() {
        guard let creds = credentials else { return }
        // 资产估值（资金 + 交易 + 金融账户）；没有资金账户读取权限时退回交易账户权益
        request(path: "/api/v5/asset/asset-valuation?ccy=USD", creds: creds) { [weak self] data, err in
            guard let self else { return }
            if let total = data?.first?["totalBal"] as? String, let v = Double(total) {
                self.apply(equity: v)
                return
            }
            self.request(path: "/api/v5/account/balance", creds: creds) { data2, err2 in
                if let total = data2?.first?["totalEq"] as? String, let v = Double(total) {
                    self.apply(equity: v)
                } else {
                    DispatchQueue.main.async { self.lastError = err2 ?? err ?? "未知错误" }
                }
            }
        }
    }

    private func apply(equity: Double) {
        DispatchQueue.main.async {
            self.totalUSD = equity
            self.lastError = nil
            self.recordSnapshot(equity: equity)

            let df = DateFormatter()
            df.dateFormat = "yyyy-MM-dd"
            let today = df.string(from: Date())
            let d = UserDefaults.standard
            if d.string(forKey: "pnlBaselineDate") != today {
                d.set(today, forKey: "pnlBaselineDate")
                d.set(self.baselineForToday(currentEquity: equity), forKey: "pnlBaselineEquity")
            }
            let baseline = d.double(forKey: "pnlBaselineEquity")
            self.todayPnl = equity - baseline
            self.todayPnlPct = baseline > 0 ? (equity - baseline) / baseline * 100 : nil
        }
    }

    /// 每 5 分钟最多记一个资产快照，保留 48 小时，用于推算 0 点基线
    private func recordSnapshot(equity: Double) {
        let d = UserDefaults.standard
        var snaps = (d.array(forKey: "equitySnapshots") as? [[Double]]) ?? []
        let now = Date().timeIntervalSince1970
        if let last = snaps.last, now - last[0] < 300 { return }
        snaps.append([now, equity])
        snaps.removeAll { now - $0[0] > 48 * 3600 }
        d.set(snaps, forKey: "equitySnapshots")
    }

    /// 今日收益基线 = 本地 0 点时刻的总资产。
    /// app 跨夜运行时取 0 点后第一次轮询的值；夜里没运行则用 0 点前后
    /// 最近的两个快照按时间线性插值；没有任何历史快照才退回当前值。
    private func baselineForToday(currentEquity: Double) -> Double {
        let snaps = (UserDefaults.standard.array(forKey: "equitySnapshots") as? [[Double]]) ?? []
        let midnight = Calendar.current.startOfDay(for: Date()).timeIntervalSince1970
        let before = snaps.last { $0[0] < midnight }
        let after = snaps.first { $0[0] >= midnight }
        if let a = after, a[0] - midnight <= 90 {
            return a[1]
        }
        if let b = before, let a = after, a[0] > b[0] {
            let ratio = (midnight - b[0]) / (a[0] - b[0])
            return b[1] + (a[1] - b[1]) * ratio
        }
        return after?[1] ?? currentEquity
    }

    // MARK: - 签名请求

    private func request(path: String, creds: OKXCredentials,
                         completion: @escaping ([[String: Any]]?, String?) -> Void) {
        guard let url = URL(string: restBase + path) else {
            completion(nil, "无效的 URL")
            return
        }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let ts = iso.string(from: Date())
        let prehash = ts + "GET" + path
        let key = SymmetricKey(data: Data(creds.secretKey.utf8))
        let mac = HMAC<SHA256>.authenticationCode(for: Data(prehash.utf8), using: key)

        var req = URLRequest(url: url)
        req.setValue(creds.apiKey, forHTTPHeaderField: "OK-ACCESS-KEY")
        req.setValue(Data(mac).base64EncodedString(), forHTTPHeaderField: "OK-ACCESS-SIGN")
        req.setValue(ts, forHTTPHeaderField: "OK-ACCESS-TIMESTAMP")
        req.setValue(creds.passphrase, forHTTPHeaderField: "OK-ACCESS-PASSPHRASE")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")

        session.dataTask(with: req) { data, _, error in
            if let error {
                completion(nil, error.localizedDescription)
                return
            }
            guard let data,
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                completion(nil, "响应解析失败")
                return
            }
            let code = obj["code"] as? String ?? "?"
            guard code == "0" else {
                let msg = (obj["msg"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                completion(nil, msg ?? "错误码 \(code)")
                return
            }
            completion(obj["data"] as? [[String: Any]], nil)
        }.resume()
    }
}
