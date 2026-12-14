import AppKit
import QuartzCore

/// 极简启动进度条：纯色幕 + 一条细进度线，加载完成即淡出
final class LaunchProgressView: NSView {
    private let track = CALayer()
    private let fill = CALayer()
    private var finished = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = Self.sheetColor(for: effectiveAppearance).cgColor

        track.backgroundColor = NSColor(calibratedWhite: 0.5, alpha: 0.18).cgColor
        track.cornerRadius = 1.5
        fill.backgroundColor = NSColor(calibratedRed: 0.18, green: 0.43, blue: 0.92, alpha: 1).cgColor
        fill.cornerRadius = 1.5
        layer?.addSublayer(track)
        layer?.addSublayer(fill)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isOpaque: Bool { false }

    static func sheetColor(for appearance: NSAppearance) -> NSColor {
        let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        return dark
            ? NSColor(calibratedRed: 0.09, green: 0.10, blue: 0.12, alpha: 1.0)
            : NSColor(calibratedRed: 0.99, green: 0.99, blue: 0.995, alpha: 1.0)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        layer?.backgroundColor = Self.sheetColor(for: effectiveAppearance).cgColor
    }

    override func layout() {
        super.layout()
        let barW: CGFloat = 160
        let barH: CGFloat = 3
        let x = (bounds.width - barW) / 2
        let y = bounds.height / 2 - barH / 2
        track.frame = CGRect(x: x, y: y, width: barW, height: barH)
        if fill.frame == .zero {
            fill.frame = CGRect(x: x, y: y, width: 0, height: barH)
        }
    }

    func start() {
        layoutSubtreeIfNeeded()
        let barW = track.frame.width
        let target = barW * 0.72
        fill.frame = CGRect(x: fill.frame.minX, y: fill.frame.minY, width: 0, height: fill.frame.height)

        let anim = CABasicAnimation(keyPath: "bounds.size.width")
        anim.fromValue = 0
        anim.toValue = target
        anim.duration = 0.55
        anim.timingFunction = CAMediaTimingFunction(name: .easeOut)
        anim.fillMode = .forwards
        anim.isRemovedOnCompletion = false
        fill.add(anim, forKey: "start")
        fill.frame.size.width = target
    }

    /// 加载完成：冲满后淡出
    func finish() {
        guard !finished else { return }
        finished = true
        let barW = track.frame.width
        fill.removeAnimation(forKey: "start")
        fill.frame.size.width = barW
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.16)
        fill.frame.size.width = barW
        CATransaction.commit()

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            guard let self else { return }
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.22
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                self.animator().alphaValue = 0
            } completionHandler: {
                self.removeFromSuperview()
            }
        }
    }
}
