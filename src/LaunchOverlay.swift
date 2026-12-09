import AppKit
import QuartzCore

/// 开启动画（重写版）
/// 结构：窗口内磨砂玻璃幕（NSVisualEffectView .withinWindow，真正模糊正文）
///      + 锁定构图（Apple 标志 + 腾格瓦笔画）+ 时序动画 + 可跳过
final class LaunchOverlayView: NSView {
    private var sheet: NSView?
    private var lockup = NSView()
    private var lockupLayer: CALayer? { lockup.layer }
    private var logoView: NSImageView?
    private var strokeLayers: [CAShapeLayer] = []
    private var finished = false
    private var generation = 0
    private var completion: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true

        // Web 内容在独立进程图层，窗口内 vibrancy 无法模糊到它，
        // 故用自适应纯色幕（近乎不透明，带极轻渐变）保证不“透底”。
        let sheet = NSView(frame: bounds)
        sheet.wantsLayer = true
        sheet.autoresizingMask = [.width, .height]
        sheet.alphaValue = 0
        sheet.layer?.backgroundColor = Self.sheetColor(for: effectiveAppearance).cgColor
        addSubview(sheet)
        self.sheet = sheet

        lockup.wantsLayer = true
        lockup.autoresizingMask = [.width, .height]
        lockup.alphaValue = 0
        addSubview(lockup)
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
        sheet?.layer?.backgroundColor = Self.sheetColor(for: effectiveAppearance).cgColor
    }

    private var ink: NSColor {
        effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(calibratedWhite: 0.96, alpha: 1)
            : NSColor(calibratedWhite: 0.07, alpha: 1)
    }

    // MARK: - 播放

    func play(completion: @escaping () -> Void) {
        guard !finished else { return }
        self.completion = completion
        generation += 1
        let gen = generation

        if bounds.isEmpty, let parent = superview { frame = parent.bounds }

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if reduceMotion {
            sheet?.alphaValue = 1
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in self?.finish() }
            return
        }

        buildLockup()
        animate(gen: gen)

        let click = NSClickGestureRecognizer(target: self, action: #selector(skip))
        addGestureRecognizer(click)
    }

    // MARK: - 构图

    private func buildLockup() {
        lockup.layer?.sublayers?.forEach { $0.removeFromSuperlayer() }
        logoView?.removeFromSuperview()
        strokeLayers.removeAll()

        let scale: CGFloat = 1.5
        let wordSize = CGSize(width: 100 * scale, height: 74 * scale)
        let logoSize = CGSize(width: 52, height: 58)
        let gap: CGFloat = 26
        let totalHeight = logoSize.height + gap + wordSize.height

        let cx = bounds.midX
        let top = bounds.midY + totalHeight / 2

        // Apple 标志
        let logo = NSImageView()
        logo.image = NSImage(systemSymbolName: "apple.logo", accessibilityDescription: nil)
        logo.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 50, weight: .regular)
        logo.contentTintColor = ink
        logo.frame = CGRect(x: cx - logoSize.width / 2,
                            y: top - logoSize.height,
                            width: logoSize.width, height: logoSize.height)
        logo.alphaValue = 0
        logo.wantsLayer = true
        logoView = logo
        lockup.addSubview(logo)

        // 腾格瓦字形（设计空间 100×74，原点在左下）
        let origin = CGPoint(x: cx - wordSize.width / 2, y: top - logoSize.height - gap - wordSize.height)
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: origin.x + x * scale, y: origin.y + y * scale)
        }

        lockup.frame = bounds

        func addStroke(_ path: NSBezierPath, width: CGFloat, delay: CFTimeInterval) {
            let shape = CAShapeLayer()
            shape.path = path.cgPath
            shape.strokeColor = ink.cgColor
            shape.fillColor = NSColor.clear.cgColor
            shape.lineWidth = width * scale
            shape.lineCap = .round
            shape.lineJoin = .round
            shape.strokeEnd = 1
            lockup.layer?.addSublayer(shape)
            strokeLayers.append(shape)

            let anim = CABasicAnimation(keyPath: "strokeEnd")
            anim.fromValue = 0
            anim.toValue = 1
            anim.beginTime = CACurrentMediaTime() + delay
            anim.duration = 0.44
            anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            anim.fillMode = .backwards
            shape.add(anim, forKey: "draw-\(delay)")
        }

        // 左字
        let stem1 = NSBezierPath()
        stem1.move(to: pt(30, 6)); stem1.line(to: pt(30, 58))
        addStroke(stem1, width: 4.0, delay: 0.10)

        addStroke(Self.quad(pt(30, 12), pt(30, 30), pt(45, 21)), width: 3.8, delay: 0.20)
        addStroke(Self.quad(pt(30, 36), pt(30, 54), pt(43, 45)), width: 3.8, delay: 0.30)

        let dot = NSBezierPath(ovalIn: CGRect(x: pt(30, 0).x - 2.2 * scale, y: pt(30, 0).y - 2.2 * scale,
                                              width: 4.4 * scale, height: 4.4 * scale))
        addStroke(dot, width: 4.0, delay: 0.38)

        // 右字
        let stem2 = NSBezierPath()
        stem2.move(to: pt(55, 6)); stem2.line(to: pt(55, 58))
        addStroke(stem2, width: 4.0, delay: 0.16)

        addStroke(Self.quad(pt(55, 12), pt(55, 34), pt(72, 23)), width: 3.8, delay: 0.26)

        let dash = NSBezierPath()
        dash.move(to: pt(52, 0)); dash.line(to: pt(58, 0))
        addStroke(dash, width: 2.2, delay: 0.34)
    }

    private static func quad(_ from: CGPoint, _ to: CGPoint, _ control: CGPoint) -> NSBezierPath {
        let c1 = CGPoint(x: from.x + 2.0 / 3.0 * (control.x - from.x),
                         y: from.y + 2.0 / 3.0 * (control.y - from.y))
        let c2 = CGPoint(x: to.x + 2.0 / 3.0 * (control.x - to.x),
                         y: to.y + 2.0 / 3.0 * (control.y - to.y))
        let p = NSBezierPath()
        p.move(to: from)
        p.curve(to: to, controlPoint1: c1, controlPoint2: c2)
        return p
    }

    // MARK: - 时序

    private func animate(gen: Int) {
        let start = CACurrentMediaTime()

        // 玻璃幕淡入
        if let sheet {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.20
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                sheet.animator().alphaValue = 1
            }
        }

        // 构图整体淡入
        lockup.alphaValue = 1

        // Apple 标志浮现
        if let logo = logoView?.layer {
            logo.opacity = 1
            let appear = CABasicAnimation(keyPath: "opacity")
            appear.fromValue = 0
            appear.toValue = 1
            appear.beginTime = start + 0.34
            appear.duration = 0.32
            appear.fillMode = .backwards
            logo.add(appear, forKey: "logo-in")

            let pop = CABasicAnimation(keyPath: "transform.scale")
            pop.fromValue = 0.88
            pop.toValue = 1
            pop.beginTime = start + 0.34
            pop.duration = 0.40
            pop.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 1.15, 0.36, 1)
            pop.fillMode = .backwards
            logo.add(pop, forKey: "logo-pop")
        }

        // 收尾：整体上浮 + 溶解
        let end = start + 0.92
        if let l = lockup.layer {
            let lift = CABasicAnimation(keyPath: "transform.translation.y")
            lift.fromValue = 0
            lift.toValue = 8
            lift.beginTime = end
            lift.duration = 0.34
            lift.fillMode = .forwards
            lift.isRemovedOnCompletion = false
            l.add(lift, forKey: "lift")
        }

        if ProcessInfo.processInfo.environment["LAUNCH_HOLD"] == "1" { return }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.92) { [weak self] in
            guard let self, self.generation == gen else { return }
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.30
                ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
                self.sheet?.animator().alphaValue = 0
            }
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.24) { [weak self] in
            guard let self, self.generation == gen else { return }
            self.finish()
        }
    }

    @objc private func skip() {
        finish()
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        generation += 1
        let done = completion
        completion = nil
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            self.animator().alphaValue = 0
        } completionHandler: {
            self.removeFromSuperview()
            done?()
        }
    }
}

extension NSBezierPath {
    var cgPath: CGPath {
        let path = CGMutablePath()
        var points = [NSPoint](repeating: .zero, count: 3)
        for i in 0..<elementCount {
            switch element(at: i, associatedPoints: &points) {
            case .moveTo: path.move(to: points[0])
            case .lineTo: path.addLine(to: points[0])
            case .curveTo: path.addCurve(to: points[2], control1: points[0], control2: points[1])
            case .closePath: path.closeSubpath()
            @unknown default: break
            }
        }
        return path
    }
}
