import AppKit

/// 覆盖在状态栏按钮上的滚动视图：新内容从上方滑入，旧内容向下滑出。
/// 不拦截鼠标事件，点击仍由状态栏按钮处理（弹出菜单）。
final class RollingStatusView: NSView {
    private var current = NSTextField(labelWithString: "")
    private var incoming = NSTextField(labelWithString: "")
    private(set) var isAnimating = false

    /// 滚动结束后回调，让外部用最新数据重绘一次（动画期间的刷新都被屏蔽了）
    var onAnimationEnd: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        for label in [current, incoming] {
            label.lineBreakMode = .byClipping
            addSubview(label)
        }
        incoming.isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("not supported") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func setContent(_ s: NSAttributedString, animated: Bool) {
        guard !isAnimating else { return }
        guard animated, bounds.height > 0 else {
            current.attributedStringValue = s
            place(current, offsetY: 0)
            return
        }
        isAnimating = true
        incoming.attributedStringValue = s
        incoming.isHidden = false
        place(incoming, offsetY: bounds.height)
        place(current, offsetY: 0)
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.45
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            move(current, offsetY: -bounds.height)
            move(incoming, offsetY: 0)
        }, completionHandler: { [self] in
            swap(&current, &incoming)
            incoming.isHidden = true
            isAnimating = false
            onAnimationEnd?()
        })
    }

    override func layout() {
        super.layout()
        if !isAnimating {
            place(current, offsetY: 0)
        }
    }

    private func place(_ label: NSTextField, offsetY: CGFloat) {
        label.sizeToFit()
        let size = label.frame.size
        let x = max(0, (bounds.width - size.width) / 2)
        let y = (bounds.height - size.height) / 2 + offsetY
        label.frame = NSRect(x: x, y: y, width: size.width, height: size.height)
    }

    private func move(_ label: NSTextField, offsetY: CGFloat) {
        let y = (bounds.height - label.frame.height) / 2 + offsetY
        label.animator().setFrameOrigin(NSPoint(x: label.frame.minX, y: y))
    }
}
