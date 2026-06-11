import Foundation

enum Format {
    /// 菜单详情用的完整价格
    static func price(_ v: Double) -> String {
        let nf = NumberFormatter()
        nf.numberStyle = .decimal
        if v >= 1000 {
            nf.minimumFractionDigits = 1
            nf.maximumFractionDigits = 1
        } else if v >= 1 {
            nf.maximumFractionDigits = 4
        } else {
            nf.maximumFractionDigits = 6
        }
        return nf.string(from: NSNumber(value: v)) ?? "\(v)"
    }

    /// 美元金额；compact 模式给状态栏用，大额省略小数。
    /// 小数位固定（min == max），数值波动时字符串宽度才稳定，状态栏不会频繁变宽。
    static func usd(_ v: Double, compact: Bool = false) -> String {
        let nf = NumberFormatter()
        nf.numberStyle = .decimal
        let av = abs(v)
        let digits = compact ? (av >= 10000 ? 0 : 2) : 2
        nf.minimumFractionDigits = digits
        nf.maximumFractionDigits = digits
        return "$" + (nf.string(from: NSNumber(value: av)) ?? "\(av)")
    }

    /// 状态栏用的紧凑价格，尽量省宽度；小数位固定以保持宽度稳定
    static func compactPrice(_ v: Double) -> String {
        let nf = NumberFormatter()
        nf.numberStyle = .decimal
        let digits: Int
        if v >= 10000 {
            digits = 0
        } else if v >= 100 {
            digits = 1
        } else if v >= 1 {
            digits = 2
        } else {
            digits = 5
        }
        nf.minimumFractionDigits = digits
        nf.maximumFractionDigits = digits
        return nf.string(from: NSNumber(value: v)) ?? "\(v)"
    }
}
