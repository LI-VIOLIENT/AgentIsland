import AppKit
import SwiftUI

public enum AgentIslandMascotAnimationState: Equatable {
    case idle
    case working
    case waitingApproval
    case completed
}

private struct AgentIslandMascotAnimationsActiveKey: EnvironmentKey {
    static let defaultValue = true
}

private struct AgentIslandMascotAnimationEpochKey: EnvironmentKey {
    static let defaultValue = 0
}

extension EnvironmentValues {
    var agentIslandMascotAnimationsActive: Bool {
        get { self[AgentIslandMascotAnimationsActiveKey.self] }
        set { self[AgentIslandMascotAnimationsActiveKey.self] = newValue }
    }

    var agentIslandMascotAnimationEpoch: Int {
        get { self[AgentIslandMascotAnimationEpochKey.self] }
        set { self[AgentIslandMascotAnimationEpochKey.self] = newValue }
    }
}

extension View {
    func agentIslandMascotAnimationsActive(_ active: Bool) -> some View {
        environment(\.agentIslandMascotAnimationsActive, active)
    }

    func agentIslandMascotAnimationEpoch(_ epoch: Int) -> some View {
        environment(\.agentIslandMascotAnimationEpoch, epoch)
    }
}

private func agentIslandMascotLerp(_ keyframes: [(CGFloat, CGFloat)], at pct: CGFloat) -> CGFloat {
    guard let first = keyframes.first else { return 0 }
    if pct <= first.0 { return first.1 }
    for index in 1..<keyframes.count {
        if pct <= keyframes[index].0 {
            let span = keyframes[index].0 - keyframes[index - 1].0
            guard span > 0 else { return keyframes[index].1 }
            let t = (pct - keyframes[index - 1].0) / span
            return keyframes[index - 1].1 + (keyframes[index].1 - keyframes[index - 1].1) * t
        }
    }
    return keyframes.last?.1 ?? 0
}

struct PululuMascotView: View {
    let size: CGFloat
    let state: AgentIslandMascotAnimationState
    @State private var alive = false
    @State private var timelineStart = Date().timeIntervalSinceReferenceDate
    @Environment(\.agentIslandMascotAnimationsActive) private var animationsActive
    @Environment(\.agentIslandMascotAnimationEpoch) private var animationEpoch

    private static let shellC = Color(red: 0.91, green: 0.93, blue: 0.96)
    private static let faceC = Color(red: 0.29, green: 0.29, blue: 0.34)
    private static let footC = Color(red: 0.95, green: 0.85, blue: 0.45)
    private static let eyeC = Color(red: 0.96, green: 0.97, blue: 1.0)
    private static let alertC = Color(red: 0.0, green: 0.85, blue: 0.77)
    private static let approvalGlowC = Color(red: 1.0, green: 0.72, blue: 0.20)
    private static let idleCycleDuration: Double = 4.8
    private static let idleSleepStart: Double = 1.15

    var body: some View {
        ZStack {
            switch state {
            case .idle:
                sleepScene
            case .working:
                workScene
            case .waitingApproval:
                alertScene
            case .completed:
                completionScene
            }
        }
        .drawingGroup(opaque: false)
        .frame(width: size, height: size)
        .clipped()
        .onAppear {
            restartTimeline()
        }
        .onChange(of: state) { _, _ in
            restartTimeline()
        }
        .onChange(of: animationEpoch) { _, _ in
            restartTimeline()
        }
    }

    @ViewBuilder
    private func timeline<Content: View>(
        every interval: TimeInterval,
        staticTime: Double = 0,
        @ViewBuilder content: @escaping (Double) -> Content
    ) -> some View {
        if animationsActive {
            TimelineView(.periodic(from: .now, by: interval)) { ctx in
                content(ctx.date.timeIntervalSinceReferenceDate - timelineStart)
            }
            .id(animationEpoch)
        } else {
            content(staticTime)
        }
    }

    private func restartTimeline() {
        alive = false
        timelineStart = Date().timeIntervalSinceReferenceDate
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            alive = true
        }
    }

    private struct V {
        let ox: CGFloat
        let oy: CGFloat
        let s: CGFloat

        init(_ sz: CGSize, w: CGFloat = 16, h: CGFloat = 16) {
            s = min(sz.width / w, sz.height / h)
            ox = (sz.width - w * s) / 2
            oy = (sz.height - h * s) / 2
        }

        func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, dy: CGFloat = 0) -> CGRect {
            CGRect(x: ox + x * s, y: oy + (y + dy) * s, width: w * s, height: h * s)
        }

        func ellipse(cx: CGFloat, cy: CGFloat, rx: CGFloat, ry: CGFloat? = nil, dy: CGFloat = 0) -> CGRect {
            let ey = ry ?? rx
            return rect(cx - rx, cy - ey, rx * 2, ey * 2, dy: dy)
        }
    }

    private func rounded(_ rect: CGRect, radius: CGFloat) -> Path {
        Path(roundedRect: rect, cornerRadius: radius)
    }

    private func drawPululu(
        _ c: GraphicsContext,
        v: V,
        dy: CGFloat = 0,
        squashX: CGFloat = 1,
        squashY: CGFloat = 1,
        eyeScale: CGFloat = 1,
        eyeOpacity: Double = 1,
        eyeYOffset: CGFloat = 0,
        eyesBright: Bool = false,
        headAngle: CGFloat = 0
    ) {
        let shellRx = 5.95 * squashX
        let shellRy = 5.95 * squashY
        let shellCy = 8.15 + (1 - squashY) * 2.2
        let faceRx = 4.15 * squashX
        let faceRy = 4.15 * squashY
        let faceCy = 6.95 + (1 - squashY) * 1.7

        c.fill(
            Path(ellipseIn: v.ellipse(cx: 8, cy: shellCy, rx: shellRx, ry: shellRy, dy: dy)),
            with: .color(Self.shellC)
        )

        var head = c
        if abs(headAngle) > 0.001 {
            let center = CGPoint(x: v.ox + 8 * v.s, y: v.oy + (faceCy + dy) * v.s)
            head.translateBy(x: center.x, y: center.y)
            head.rotate(by: .radians(Double(headAngle)))
            head.translateBy(x: -center.x, y: -center.y)
        }

        head.fill(
            Path(ellipseIn: v.ellipse(cx: 8, cy: faceCy, rx: faceRx, ry: faceRy, dy: dy)),
            with: .color(Self.faceC)
        )
        drawEyes(head, v: v, dy: dy + eyeYOffset, scale: eyeScale, opacity: eyeOpacity, bright: eyesBright)

        c.fill(
            Path(ellipseIn: v.ellipse(cx: 4.45, cy: 11.25, rx: 1.1, ry: 1.25, dy: dy)),
            with: .color(Self.footC)
        )
        c.fill(
            Path(ellipseIn: v.ellipse(cx: 11.55, cy: 11.25, rx: 1.1, ry: 1.25, dy: dy)),
            with: .color(Self.footC)
        )
    }

    private func drawEyes(
        _ c: GraphicsContext,
        v: V,
        dy: CGFloat,
        scale: CGFloat,
        opacity: Double,
        bright: Bool
    ) {
        let openness = scale < 0.25 ? 0 : min(scale, 1.25)
        let closed = 1 - min(openness, 1)
        let w = 1.30 + closed * 0.08
        let h = 0.22 + openness * 1.58
        let cy: CGFloat = 6.72
        let left = v.rect(6.05 - w / 2, cy - h / 2, w, h, dy: dy)
        let right = v.rect(9.95 - w / 2, cy - h / 2, w, h, dy: dy)
        let color = bright ? Color.white : Self.eyeC
        let radius = min(w, h) * v.s * 0.5

        if bright {
            c.fill(
                rounded(left.insetBy(dx: -0.1 * v.s, dy: -0.12 * v.s), radius: radius),
                with: .color(Color(red: 0.52, green: 0.61, blue: 1.0).opacity(0.26))
            )
            c.fill(
                rounded(right.insetBy(dx: -0.1 * v.s, dy: -0.12 * v.s), radius: radius),
                with: .color(Color(red: 0.52, green: 0.61, blue: 1.0).opacity(0.26))
            )
        }

        c.fill(rounded(left, radius: radius), with: .color(color.opacity(opacity)))
        c.fill(rounded(right, radius: radius), with: .color(color.opacity(opacity)))
    }

    private func drawBang(_ c: GraphicsContext, v: V, pct: CGFloat, jumpY: CGFloat) {
        let opacity = agentIslandMascotLerp([
            (0, 0), (0.03, 1), (0.10, 1), (0.55, 1), (0.62, 0), (1, 0),
        ], at: pct)
        guard opacity > 0.01 else { return }

        let scale = agentIslandMascotLerp([
            (0, 0.3), (0.03, 1.3), (0.10, 1.0), (0.55, 1.0), (0.62, 0.6), (1, 0.6),
        ], at: pct)
        let bw: CGFloat = 1.65 * scale
        let bx: CGFloat = 13
        let by: CGFloat = 1.0 + jumpY * 0.15
        c.fill(
            rounded(v.rect(bx, by, bw, 3.5 * scale, dy: 0), radius: bw * v.s * 0.45),
            with: .color(Self.alertC.opacity(Double(opacity)))
        )
        c.fill(
            rounded(v.rect(bx, by + 4.05 * scale, bw, 1.45 * scale, dy: 0), radius: bw * v.s * 0.45),
            with: .color(Self.alertC.opacity(Double(opacity)))
        )
    }

    private func drawCompletionBadge(_ c: GraphicsContext, v: V, pct: CGFloat) {
        let fade = pct < 0.92 ? 1.0 : max(0, (1.0 - pct) / 0.08)
        let badgeScale = agentIslandMascotLerp([
            (0, 0.15), (0.10, 1.20), (0.20, 0.94),
            (0.32, 1.0), (0.92, 1.0), (1, 0.90),
        ], at: pct)
        let cx: CGFloat = 8
        let cy: CGFloat = 8.05
        let badgeR: CGFloat = 5.95 * badgeScale

        c.fill(
            Path(ellipseIn: v.ellipse(cx: cx, cy: cy, rx: badgeR, ry: badgeR)),
            with: .color(Self.alertC.opacity(Double(fade)))
        )
        c.fill(
            Path(ellipseIn: v.ellipse(
                cx: cx - 1.55 * badgeScale,
                cy: cy - 1.85 * badgeScale,
                rx: 1.08 * badgeScale,
                ry: 0.55 * badgeScale
            )),
            with: .color(Color.white.opacity(Double(0.25 * fade)))
        )

        var check = Path()
        check.move(to: CGPoint(x: v.ox + (cx - 2.38 * badgeScale) * v.s, y: v.oy + (cy + 0.18 * badgeScale) * v.s))
        check.addLine(to: CGPoint(x: v.ox + (cx - 0.62 * badgeScale) * v.s, y: v.oy + (cy + 1.86 * badgeScale) * v.s))
        check.addLine(to: CGPoint(x: v.ox + (cx + 2.92 * badgeScale) * v.s, y: v.oy + (cy - 2.10 * badgeScale) * v.s))
        c.stroke(
            check,
            with: .color(Color.white.opacity(Double(fade))),
            style: StrokeStyle(lineWidth: 1.10 * badgeScale * v.s, lineCap: .round, lineJoin: .round)
        )
    }

    private var sleepScene: some View {
        timeline(every: 0.25) { t in
            ZStack {
                sleepCanvas(t: t)
                floatingZs(t: t)
            }
        }
    }

    private func floatingZs(t: Double) -> some View {
        ZStack {
            ForEach(0..<3, id: \.self) { i in
                let ci = Double(i)
                let idleTime = t.truncatingRemainder(dividingBy: Self.idleCycleDuration)
                let sleepElapsed = idleTime - Self.idleSleepStart
                let cycle = 2.8 + ci * 0.3
                let delay = ci * 0.9
                let localT = sleepElapsed - delay
                let phase = localT >= 0 ? (localT.truncatingRemainder(dividingBy: cycle)) / cycle : 0
                let p = max(0, phase)
                let fontSize = max(6, size * CGFloat(0.18 + p * 0.10))
                let baseOpacity = 0.7 - ci * 0.1
                let sleepOpacity = sleepElapsed >= delay ? 1.0 : 0.0
                let opacity = sleepOpacity * (p < 0.8 ? baseOpacity : (1.0 - p) * 3.5 * baseOpacity)
                let xOff = size * CGFloat(0.08 + ci * 0.06 + sin(p * .pi * 2) * 0.03)
                let yOff = -size * CGFloat(0.15 + p * 0.38)
                Text("z")
                    .font(.system(size: fontSize, weight: .black, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(opacity))
                    .offset(x: xOff, y: yOff)
            }
        }
    }

    private func sleepCanvas(t: Double) -> some View {
        let idleTime = t.truncatingRemainder(dividingBy: Self.idleCycleDuration)
        let phase = idleTime / Self.idleCycleDuration
        let float = sin(phase * .pi * 2) * 0.55
        let breathe = sin(phase * .pi * 2 + 0.6)
        let eyeScale = agentIslandMascotLerp([
            (0.0, 1.10),
            (CGFloat(Self.idleSleepStart - 0.18), 1.10),
            (CGFloat(Self.idleSleepStart), 0.0),
            (CGFloat(Self.idleCycleDuration - 0.28), 0.0),
            (CGFloat(Self.idleCycleDuration), 1.10),
        ], at: CGFloat(idleTime))

        return Canvas(rendersAsynchronously: true) { c, sz in
            let v = V(sz)
            drawPululu(
                c,
                v: v,
                dy: float,
                squashX: 1 + breathe * 0.012,
                squashY: 1 - breathe * 0.010,
                eyeScale: eyeScale,
                eyeOpacity: 0.95
            )
        }
    }

    private var workScene: some View {
        timeline(every: 0.10) { t in
            workCanvas(t: t)
        }
    }

    private func workCanvas(t: Double) -> some View {
        let bounce = sin(t * 2 * .pi / 0.38) * 0.75
        let breathe = sin(t * 2 * .pi / 2.6)
        let blinkPhase = t.truncatingRemainder(dividingBy: 3.2)
        let eyeScale: CGFloat = blinkPhase > 1.15 && blinkPhase < 1.26 ? 0.0 : 1.0
        let headTurn = CGFloat(sin(t * 2 * .pi / 0.86)) * 0.26

        return Canvas(rendersAsynchronously: true) { c, sz in
            let v = V(sz)
            let dy = CGFloat(bounce - 0.25)
            let squashY: CGFloat = dy > 0.25 ? 0.98 : 1.0

            drawPululu(
                c,
                v: v,
                dy: dy,
                squashX: 1.0 + CGFloat(breathe) * 0.008 + (dy > 0.25 ? 0.018 : 0),
                squashY: squashY,
                eyeScale: eyeScale,
                eyeOpacity: 1,
                eyeYOffset: 0.18,
                eyesBright: true,
                headAngle: headTurn
            )
        }
    }

    private var alertScene: some View {
        let glowActive = alive && animationsActive
        return ZStack {
            Circle()
                .fill(Self.approvalGlowC.opacity(glowActive ? 0.14 : 0))
                .frame(width: size * 0.86)
                .blur(radius: size * 0.06)
                .animation(
                    animationsActive ? .easeInOut(duration: 0.48).repeatForever(autoreverses: true) : .default,
                    value: glowActive
                )

            timeline(every: 0.10) { t in
                alertCanvas(t: t)
            }
        }
    }

    private func alertCanvas(t: Double) -> some View {
        let cycle = t.truncatingRemainder(dividingBy: 3.5)
        let pct = CGFloat(cycle / 3.5)
        let jumpY = agentIslandMascotLerp([
            (0, 0), (0.03, 0), (0.10, -0.4), (0.15, 0.55),
            (0.175, -3.7), (0.20, -3.7), (0.25, 0.55),
            (0.275, -3.0), (0.30, -3.0), (0.35, 0.45),
            (0.375, -1.9), (0.40, -1.9), (0.45, 0.36),
            (0.475, -1.1), (0.50, -1.1), (0.55, 0.18),
            (0.62, 0), (1, 0),
        ], at: pct)

        let landing = max(0, jumpY)
        let squashX = 1 + landing * 0.08
        let squashY = 1 - landing * 0.05
        let eyeScale: CGFloat = pct > 0.03 && pct < 0.16 ? 1.22 : 1.0
        let shakeX: CGFloat = pct > 0.08 && pct < 0.62 ? sin(pct * .pi * 18) * 0.55 : 0
        let headWobble: CGFloat = pct > 0.08 && pct < 0.62 ? sin(pct * .pi * 16) * 0.23 : 0

        return Canvas(rendersAsynchronously: true) { c, sz in
            let v = V(sz)
            var body = c
            body.translateBy(x: shakeX * v.s, y: 0)
            drawPululu(
                body,
                v: v,
                dy: jumpY,
                squashX: squashX,
                squashY: squashY,
                eyeScale: eyeScale,
                eyeOpacity: 1,
                eyeYOffset: pct > 0.03 && pct < 0.16 ? -0.16 : 0,
                eyesBright: true,
                headAngle: headWobble
            )
            drawBang(c, v: v, pct: pct, jumpY: jumpY)
        }
    }

    private var completionScene: some View {
        timeline(every: 0.10) { t in
            completionCanvas(t: t)
        }
    }

    private func completionCanvas(t: Double) -> some View {
        let cycleDuration: Double = 2.05
        let cycle = t.truncatingRemainder(dividingBy: cycleDuration)
        let pct = CGFloat(cycle / cycleDuration)
        let mascotPct = min(1, pct / 0.58)
        let badgePct = max(0, min(1, (pct - 0.54) / 0.46))
        let jumpPhase = mascotPct * 3.0
        let jumpLocal = jumpPhase.truncatingRemainder(dividingBy: 1.0)
        let hop = -sin(jumpLocal * .pi) * (2.05 + mascotPct * 0.55)
        let disappear = agentIslandMascotLerp([
            (0, 1), (0.78, 1), (1, 0),
        ], at: mascotPct)
        let shrink = agentIslandMascotLerp([
            (0, 1), (0.78, 1), (1, 0.18),
        ], at: mascotPct)
        let headNod = sin(Double(jumpPhase) * .pi * 2) * 0.18
        let eyePulse = 1.04 + sin(Double(jumpPhase) * .pi * 2) * 0.07

        return Canvas(rendersAsynchronously: true) { c, sz in
            let v = V(sz)
            if mascotPct < 1 {
                let dy = hop
                var mascot = c
                let center = CGPoint(x: v.ox + 8 * v.s, y: v.oy + 8.15 * v.s)
                mascot.translateBy(x: center.x, y: center.y)
                mascot.scaleBy(x: shrink, y: shrink)
                mascot.translateBy(x: -center.x, y: -center.y)
                mascot.opacity = Double(disappear)
                drawPululu(
                    mascot,
                    v: v,
                    dy: dy,
                    squashX: 1.0 + max(0, dy) * 0.035,
                    squashY: 1.0 - max(0, dy) * 0.025,
                    eyeScale: eyePulse,
                    eyeOpacity: 1,
                    eyeYOffset: 0.02,
                    eyesBright: true,
                    headAngle: headNod
                )
            }
            if badgePct > 0 {
                drawCompletionBadge(c, v: v, pct: badgePct)
            }
        }
    }
}

struct SpriteMascotConfig {
    let image: Image?
    let fallbackColor: Color
    let alertColor: Color
    let completionBadgeColor: Color
    let eyeColor: Color
    let approvalGlowColor: Color
    let bodyScale: CGFloat
    let eyeLeftX: CGFloat
    let eyeRightX: CGFloat
    let eyeY: CGFloat
    let eyeRxBase: CGFloat
    let eyeRxClosedAdd: CGFloat
    let eyeRyMin: CGFloat
    let eyeRyOpen: CGFloat
    let eyeRyClosedAdd: CGFloat

    private static func makeSpriteImage(_ nsImage: NSImage?) -> Image? {
        guard let nsImage else { return nil }
        if let cgImage = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            return Image(decorative: cgImage, scale: 2.0)
        }
        return Image(nsImage: nsImage)
    }

    static let tarara = SpriteMascotConfig(
        image: makeSpriteImage(AgentIslandAssets.tararaMascotImage),
        fallbackColor: Color(red: 1.0, green: 0.72, blue: 0.20),
        alertColor: Color(red: 0.0, green: 0.85, blue: 0.77),
        completionBadgeColor: Color(red: 0.0, green: 0.85, blue: 0.77),
        eyeColor: Color(red: 0.239, green: 0.447, blue: 0.894),
        approvalGlowColor: Color(red: 0.0, green: 0.85, blue: 0.77),
        bodyScale: 1.0,
        eyeLeftX: 6.9,
        eyeRightX: 9.7,
        eyeY: 10.40,
        eyeRxBase: 0.585,
        eyeRxClosedAdd: 0.55,
        eyeRyMin: 0.40,
        eyeRyOpen: 0.98,
        eyeRyClosedAdd: 0.08
    )

    static let boli = SpriteMascotConfig(
        image: makeSpriteImage(AgentIslandAssets.boliMascotImage),
        fallbackColor: Color(red: 0.96, green: 0.48, blue: 0.48),
        alertColor: Color(red: 0.949, green: 0.988, blue: 0.463),
        completionBadgeColor: Color(red: 0.620, green: 0.761, blue: 0.961),
        eyeColor: .black,
        approvalGlowColor: Color(red: 0.949, green: 0.988, blue: 0.463),
        bodyScale: 0.80,
        eyeLeftX: 5.63,
        eyeRightX: 10.63,
        eyeY: 8.13,
        eyeRxBase: 0.88,
        eyeRxClosedAdd: 0.28,
        eyeRyMin: 0.30,
        eyeRyOpen: 0.88,
        eyeRyClosedAdd: 0.08
    )

    static let whitesnow = SpriteMascotConfig(
        image: makeSpriteImage(AgentIslandAssets.whitesnowMascotImage),
        fallbackColor: Color(red: 0.92, green: 0.16, blue: 0.13),
        alertColor: Color(red: 0.976, green: 0.882, blue: 0.345),
        completionBadgeColor: Color(red: 0.569, green: 0.682, blue: 0.373),
        eyeColor: .black,
        approvalGlowColor: Color(red: 0.976, green: 0.882, blue: 0.345),
        bodyScale: 1.0,
        eyeLeftX: 6.86,
        eyeRightX: 9.50,
        eyeY: 9.64,
        eyeRxBase: 0.465,
        eyeRxClosedAdd: 0.48,
        eyeRyMin: 0.39,
        eyeRyOpen: 1.02,
        eyeRyClosedAdd: 0.09
    )

    static let annie = SpriteMascotConfig(
        image: makeSpriteImage(AgentIslandAssets.annieMascotImage),
        fallbackColor: Color(red: 0.98, green: 0.56, blue: 0.68),
        alertColor: Color(red: 0.992, green: 0.388, blue: 0.549),
        completionBadgeColor: Color(red: 0.467, green: 0.769, blue: 0.918),
        eyeColor: Color(red: 0.682, green: 0.129, blue: 0.275),
        approvalGlowColor: Color(red: 0.992, green: 0.388, blue: 0.549),
        bodyScale: 1.0,
        eyeLeftX: 6.31,
        eyeRightX: 9.56,
        eyeY: 11.69,
        eyeRxBase: 0.585,
        eyeRxClosedAdd: 0.55,
        eyeRyMin: 0.40,
        eyeRyOpen: 0.98,
        eyeRyClosedAdd: 0.08
    )

    static let chaku = SpriteMascotConfig(
        image: makeSpriteImage(AgentIslandAssets.chakuMascotImage),
        fallbackColor: Color(red: 0.98, green: 0.72, blue: 0.20),
        alertColor: Color(red: 0.992, green: 0.812, blue: 0.271),
        completionBadgeColor: Color(red: 0.129, green: 0.741, blue: 0.682),
        eyeColor: Color(red: 0.992, green: 0.812, blue: 0.271),
        approvalGlowColor: Color(red: 0.992, green: 0.812, blue: 0.271),
        bodyScale: 1.0,
        eyeLeftX: 6.19,
        eyeRightX: 9.69,
        eyeY: 9.69,
        eyeRxBase: 0.585,
        eyeRxClosedAdd: 0.55,
        eyeRyMin: 0.40,
        eyeRyOpen: 0.98,
        eyeRyClosedAdd: 0.08
    )

    static let muffin = SpriteMascotConfig(
        image: makeSpriteImage(AgentIslandAssets.muffinMascotImage),
        fallbackColor: Color(red: 0.96, green: 0.48, blue: 0.48),
        alertColor: Color(red: 1.0, green: 0.306, blue: 0.192),
        completionBadgeColor: Color(red: 0.490, green: 0.600, blue: 0.835),
        eyeColor: .black,
        approvalGlowColor: Color(red: 1.0, green: 0.306, blue: 0.192),
        bodyScale: 1.0,
        eyeLeftX: 5.56,
        eyeRightX: 10.56,
        eyeY: 9.31,
        eyeRxBase: 0.585,
        eyeRxClosedAdd: 0.55,
        eyeRyMin: 0.40,
        eyeRyOpen: 0.98,
        eyeRyClosedAdd: 0.08
    )

    static let cindy = SpriteMascotConfig(
        image: makeSpriteImage(AgentIslandAssets.cindyMascotImage),
        fallbackColor: Color(red: 0.251, green: 0.255, blue: 0.322),
        alertColor: Color(red: 0.875, green: 0.180, blue: 0.153),
        completionBadgeColor: Color(red: 0.404, green: 0.463, blue: 0.941),
        eyeColor: Color(red: 0.420, green: 0.239, blue: 0.196),
        approvalGlowColor: Color(red: 0.875, green: 0.180, blue: 0.153),
        bodyScale: 1.0,
        eyeLeftX: 6.71,
        eyeRightX: 9.30,
        eyeY: 9.50,
        eyeRxBase: 0.585,
        eyeRxClosedAdd: 0.55,
        eyeRyMin: 0.40,
        eyeRyOpen: 0.98,
        eyeRyClosedAdd: 0.08
    )

    static let blackcat = SpriteMascotConfig(
        image: makeSpriteImage(AgentIslandAssets.blackcatMascotImage),
        fallbackColor: Color(red: 0.169, green: 0.196, blue: 0.220),
        alertColor: Color(red: 0.875, green: 0.180, blue: 0.153),
        completionBadgeColor: Color(red: 0.404, green: 0.463, blue: 0.941),
        eyeColor: Color(red: 0.992, green: 0.812, blue: 0.271),
        approvalGlowColor: Color(red: 0.875, green: 0.180, blue: 0.153),
        bodyScale: 1.0,
        eyeLeftX: 5.95,
        eyeRightX: 10.05,
        eyeY: 9.05,
        eyeRxBase: 0.585,
        eyeRxClosedAdd: 0.55,
        eyeRyMin: 0.40,
        eyeRyOpen: 0.98,
        eyeRyClosedAdd: 0.08
    )

    static let erika = SpriteMascotConfig(
        image: makeSpriteImage(AgentIslandAssets.erikaMascotImage),
        fallbackColor: Color(red: 0.329, green: 0.302, blue: 0.337),
        alertColor: Color(red: 0.953, green: 0.796, blue: 0.314),
        completionBadgeColor: Color(red: 0.353, green: 0.612, blue: 0.667),
        eyeColor: Color(red: 0.529, green: 0.365, blue: 0.259),
        approvalGlowColor: Color(red: 0.953, green: 0.796, blue: 0.314),
        bodyScale: 1.0,
        eyeLeftX: 6.84,
        eyeRightX: 9.16,
        eyeY: 10.75,
        eyeRxBase: 0.585,
        eyeRxClosedAdd: 0.55,
        eyeRyMin: 0.40,
        eyeRyOpen: 0.98,
        eyeRyClosedAdd: 0.08
    )
}

public enum AgentIslandMascotCatalog {
    public static let skins: [String] = [
        "cindy",
        "blackcat",
        "pululu",
        "tarara",
        "boli",
        "whitesnow",
        "annie",
        "chaku",
        "muffin",
        "erika",
    ]

    public static func displayName(for skin: String) -> String {
        switch skin {
        case "cindy": return "Cindy"
        case "blackcat": return "黑猫"
        case "pululu": return "Pululu"
        case "tarara": return "Tarara"
        case "boli": return "Boli"
        case "whitesnow": return "Whitesnow"
        case "annie": return "Annie"
        case "chaku": return "Chaku"
        case "muffin": return "Muffin"
        case "erika": return "Erika"
        default: return skin.capitalized
        }
    }

    static func spriteConfig(for skin: String) -> SpriteMascotConfig? {
        switch skin {
        case "tarara": return .tarara
        case "boli": return .boli
        case "whitesnow": return .whitesnow
        case "annie": return .annie
        case "chaku": return .chaku
        case "muffin": return .muffin
        case "cindy": return .cindy
        case "blackcat": return .blackcat
        case "erika": return .erika
        default: return nil
        }
    }
}

struct SpriteMascotView: View {
    let size: CGFloat
    let state: AgentIslandMascotAnimationState
    let config: SpriteMascotConfig
    @State private var alive = false
    @State private var timelineStart = Date().timeIntervalSinceReferenceDate
    @Environment(\.agentIslandMascotAnimationsActive) private var animationsActive
    @Environment(\.agentIslandMascotAnimationEpoch) private var animationEpoch
    private static let idleCycleDuration: Double = 4.9
    private static let idleSleepStart: Double = 1.15

    var body: some View {
        ZStack {
            switch state {
            case .idle:
                sleepScene
            case .working:
                workScene
            case .waitingApproval:
                alertScene
            case .completed:
                completionScene
            }
        }
        .drawingGroup(opaque: false)
        .frame(width: size, height: size)
        .clipped()
        .onAppear {
            restartTimeline()
        }
        .onChange(of: state) { _, _ in
            restartTimeline()
        }
        .onChange(of: animationEpoch) { _, _ in
            restartTimeline()
        }
    }

    @ViewBuilder
    private func timeline<Content: View>(
        every interval: TimeInterval,
        staticTime: Double = 0,
        @ViewBuilder content: @escaping (Double) -> Content
    ) -> some View {
        if animationsActive {
            TimelineView(.periodic(from: .now, by: interval)) { ctx in
                content(ctx.date.timeIntervalSinceReferenceDate - timelineStart)
            }
            .id(animationEpoch)
        } else {
            content(staticTime)
        }
    }

    private func restartTimeline() {
        alive = false
        timelineStart = Date().timeIntervalSinceReferenceDate
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            alive = true
        }
    }

    private struct V {
        let ox: CGFloat
        let oy: CGFloat
        let s: CGFloat

        init(_ sz: CGSize, w: CGFloat = 16, h: CGFloat = 16) {
            s = min(sz.width / w, sz.height / h)
            ox = (sz.width - w * s) / 2
            oy = (sz.height - h * s) / 2
        }

        func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, dy: CGFloat = 0) -> CGRect {
            CGRect(x: ox + x * s, y: oy + (y + dy) * s, width: w * s, height: h * s)
        }

        func ellipse(cx: CGFloat, cy: CGFloat, rx: CGFloat, ry: CGFloat? = nil, dy: CGFloat = 0) -> CGRect {
            let ey = ry ?? rx
            return rect(cx - rx, cy - ey, rx * 2, ey * 2, dy: dy)
        }

        func point(_ x: CGFloat, _ y: CGFloat, dy: CGFloat = 0) -> CGPoint {
            CGPoint(x: ox + x * s, y: oy + (y + dy) * s)
        }
    }

    private func rounded(_ rect: CGRect, radius: CGFloat) -> Path {
        Path(roundedRect: rect, cornerRadius: radius)
    }

    private func drawSprite(
        _ c: GraphicsContext,
        v: V,
        dy: CGFloat = 0,
        x: CGFloat = 0,
        scaleX: CGFloat = 1,
        scaleY: CGFloat = 1,
        opacity: Double = 1,
        eyeScale: CGFloat = 1,
        eyeOpacity: Double = 1,
        eyeYOffset: CGFloat = 0,
        angle: CGFloat = 0
    ) {
        var sprite = c
        let center = v.point(8 + x, 8.1, dy: dy)
        sprite.translateBy(x: center.x, y: center.y)
        sprite.rotate(by: .radians(Double(angle)))
        sprite.scaleBy(x: scaleX * config.bodyScale, y: scaleY * config.bodyScale)
        sprite.translateBy(x: -center.x, y: -center.y)
        sprite.opacity = opacity

        if let image = config.image {
            sprite.draw(image, in: v.rect(x, 0, 16, 16, dy: dy))
        } else {
            sprite.fill(
                Path(ellipseIn: v.ellipse(cx: 8 + x, cy: 8.1, rx: 5.8, ry: 5.8, dy: dy)),
                with: .color(config.fallbackColor)
            )
        }
        drawEyes(sprite, v: v, dy: dy + eyeYOffset, x: x, scale: eyeScale, opacity: eyeOpacity)
    }

    private func drawEyes(
        _ c: GraphicsContext,
        v: V,
        dy: CGFloat,
        x: CGFloat,
        scale: CGFloat,
        opacity: Double
    ) {
        let openness = scale < 0.25 ? 0 : min(scale, 1.18)
        let closed = 1 - min(openness, 1)
        let rx = config.eyeRxBase + config.eyeRxClosedAdd * closed
        let ry = max(config.eyeRyMin, config.eyeRyOpen * openness + config.eyeRyClosedAdd * closed)
        let cy = config.eyeY
        c.fill(
            Path(ellipseIn: v.ellipse(cx: config.eyeLeftX + x, cy: cy, rx: rx, ry: ry, dy: dy)),
            with: .color(config.eyeColor.opacity(opacity))
        )
        c.fill(
            Path(ellipseIn: v.ellipse(cx: config.eyeRightX + x, cy: cy, rx: rx, ry: ry, dy: dy)),
            with: .color(config.eyeColor.opacity(opacity))
        )
    }

    private func drawBang(_ c: GraphicsContext, v: V, pct: CGFloat, jumpY: CGFloat) {
        let opacity = agentIslandMascotLerp([
            (0, 0), (0.03, 1), (0.10, 1), (0.55, 1), (0.62, 0), (1, 0),
        ], at: pct)
        guard opacity > 0.01 else { return }
        let scale = agentIslandMascotLerp([
            (0, 0.3), (0.03, 1.3), (0.10, 1.0), (0.55, 1.0), (0.62, 0.6), (1, 0.6),
        ], at: pct)
        let bw: CGFloat = 1.65 * scale
        let bx: CGFloat = 13
        let by: CGFloat = 1.0 + jumpY * 0.15
        c.fill(
            rounded(v.rect(bx, by, bw, 3.5 * scale), radius: bw * v.s * 0.45),
            with: .color(config.alertColor.opacity(Double(opacity)))
        )
        c.fill(
            rounded(v.rect(bx, by + 4.05 * scale, bw, 1.45 * scale), radius: bw * v.s * 0.45),
            with: .color(config.alertColor.opacity(Double(opacity)))
        )
    }

    private func drawCompletionBadge(_ c: GraphicsContext, v: V, pct: CGFloat) {
        let fade = pct < 0.92 ? 1.0 : max(0, (1.0 - pct) / 0.08)
        let badgeScale = agentIslandMascotLerp([
            (0, 0.15), (0.10, 1.20), (0.20, 0.94),
            (0.32, 1.0), (0.92, 1.0), (1, 0.90),
        ], at: pct)
        let cx: CGFloat = 8
        let cy: CGFloat = 8.05
        let badgeR: CGFloat = 5.95 * badgeScale

        c.fill(
            Path(ellipseIn: v.ellipse(cx: cx, cy: cy, rx: badgeR, ry: badgeR)),
            with: .color(config.completionBadgeColor.opacity(Double(fade)))
        )
        c.fill(
            Path(ellipseIn: v.ellipse(
                cx: cx - 1.55 * badgeScale,
                cy: cy - 1.85 * badgeScale,
                rx: 1.08 * badgeScale,
                ry: 0.55 * badgeScale
            )),
            with: .color(Color.white.opacity(Double(0.25 * fade)))
        )

        var check = Path()
        check.move(to: CGPoint(x: v.ox + (cx - 2.38 * badgeScale) * v.s, y: v.oy + (cy + 0.18 * badgeScale) * v.s))
        check.addLine(to: CGPoint(x: v.ox + (cx - 0.62 * badgeScale) * v.s, y: v.oy + (cy + 1.86 * badgeScale) * v.s))
        check.addLine(to: CGPoint(x: v.ox + (cx + 2.92 * badgeScale) * v.s, y: v.oy + (cy - 2.10 * badgeScale) * v.s))
        c.stroke(
            check,
            with: .color(Color.white.opacity(Double(fade))),
            style: StrokeStyle(lineWidth: 1.10 * badgeScale * v.s, lineCap: .round, lineJoin: .round)
        )
    }

    private var sleepScene: some View {
        timeline(every: 0.25) { t in
            ZStack {
                sleepCanvas(t: t)
                floatingZs(t: t)
            }
        }
    }

    private func floatingZs(t: Double) -> some View {
        ZStack {
            ForEach(0..<3, id: \.self) { i in
                let ci = Double(i)
                let idleTime = t.truncatingRemainder(dividingBy: Self.idleCycleDuration)
                let sleepElapsed = idleTime - Self.idleSleepStart
                let cycle = 2.8 + ci * 0.3
                let delay = ci * 0.9
                let localT = sleepElapsed - delay
                let phase = localT >= 0 ? (localT.truncatingRemainder(dividingBy: cycle)) / cycle : 0
                let p = max(0, phase)
                let fontSize = max(6, size * CGFloat(0.18 + p * 0.10))
                let baseOpacity = 0.74 - ci * 0.1
                let sleepOpacity = sleepElapsed >= delay ? 1.0 : 0.0
                let opacity = sleepOpacity * (p < 0.8 ? baseOpacity : (1.0 - p) * 3.5 * baseOpacity)
                let xOff = size * CGFloat(0.10 + ci * 0.05 + sin(p * .pi * 2) * 0.03)
                let yOff = -size * CGFloat(0.16 + p * 0.38)
                Text("z")
                    .font(.system(size: fontSize, weight: .black, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(opacity))
                    .offset(x: xOff, y: yOff)
            }
        }
    }

    private func sleepCanvas(t: Double) -> some View {
        let idleTime = t.truncatingRemainder(dividingBy: Self.idleCycleDuration)
        let phase = idleTime / Self.idleCycleDuration
        let float = sin(phase * .pi * 2) * 0.42
        let breathe = sin(phase * .pi * 2 + 0.6)
        let eyeScale = agentIslandMascotLerp([
            (0.0, 1.08),
            (CGFloat(Self.idleSleepStart - 0.18), 1.08),
            (CGFloat(Self.idleSleepStart), 0.0),
            (CGFloat(Self.idleCycleDuration - 0.28), 0.0),
            (CGFloat(Self.idleCycleDuration), 1.08),
        ], at: CGFloat(idleTime))

        return Canvas(rendersAsynchronously: true) { c, sz in
            let v = V(sz)
            drawSprite(
                c,
                v: v,
                dy: float,
                scaleX: 1 + breathe * 0.012,
                scaleY: 1 - breathe * 0.010,
                eyeScale: eyeScale,
                eyeOpacity: 0.96,
                angle: CGFloat(breathe) * 0.04
            )
        }
    }

    private var workScene: some View {
        timeline(every: 0.10) { t in
            workCanvas(t: t)
        }
    }

    private func workCanvas(t: Double) -> some View {
        let bounce = sin(t * 2 * .pi / 0.38) * 0.72
        let breathe = sin(t * 2 * .pi / 2.5)
        let blinkPhase = t.truncatingRemainder(dividingBy: 3.1)
        let eyeScale: CGFloat = blinkPhase > 1.12 && blinkPhase < 1.23 ? 0.0 : 1.0
        let headTurn = CGFloat(sin(t * 2 * .pi / 0.84)) * 0.22
        let xShift = CGFloat(sin(t * 2 * .pi / 0.72)) * 0.18

        return Canvas(rendersAsynchronously: true) { c, sz in
            let v = V(sz)
            let dy = bounce - 0.25
            drawSprite(
                c,
                v: v,
                dy: dy,
                x: xShift,
                scaleX: 1.0 + breathe * 0.008 + (dy > 0.25 ? 0.018 : 0),
                scaleY: dy > 0.25 ? 0.98 : 1.0,
                eyeScale: eyeScale,
                eyeOpacity: 1,
                eyeYOffset: 0.05,
                angle: headTurn
            )
        }
    }

    private var alertScene: some View {
        let glowActive = alive && animationsActive
        return ZStack {
            Circle()
                .fill(config.approvalGlowColor.opacity(glowActive ? 0.12 : 0))
                .frame(width: size * 0.92)
                .blur(radius: size * 0.06)
                .animation(
                    animationsActive ? .easeInOut(duration: 0.48).repeatForever(autoreverses: true) : .default,
                    value: glowActive
                )

            timeline(every: 0.10) { t in
                alertCanvas(t: t)
            }
        }
    }

    private func alertCanvas(t: Double) -> some View {
        let cycle = t.truncatingRemainder(dividingBy: 3.5)
        let pct = CGFloat(cycle / 3.5)
        let jumpY = agentIslandMascotLerp([
            (0, 0), (0.03, 0), (0.10, -0.4), (0.15, 0.55),
            (0.175, -3.7), (0.20, -3.7), (0.25, 0.55),
            (0.275, -3.0), (0.30, -3.0), (0.35, 0.45),
            (0.375, -1.9), (0.40, -1.9), (0.45, 0.36),
            (0.475, -1.1), (0.50, -1.1), (0.55, 0.18),
            (0.62, 0), (1, 0),
        ], at: pct)
        let landing = max(0, jumpY)
        let eyeScale: CGFloat = pct > 0.03 && pct < 0.16 ? 1.16 : 1.0
        let shakeX: CGFloat = pct > 0.08 && pct < 0.62 ? sin(pct * .pi * 18) * 0.55 : 0
        let headWobble: CGFloat = pct > 0.08 && pct < 0.62 ? sin(pct * .pi * 16) * 0.20 : 0

        return Canvas(rendersAsynchronously: true) { c, sz in
            let v = V(sz)
            drawSprite(
                c,
                v: v,
                dy: jumpY,
                x: shakeX,
                scaleX: 1 + landing * 0.08,
                scaleY: 1 - landing * 0.05,
                eyeScale: eyeScale,
                eyeOpacity: 1,
                eyeYOffset: pct > 0.03 && pct < 0.16 ? -0.12 : 0,
                angle: headWobble
            )
            drawBang(c, v: v, pct: pct, jumpY: jumpY)
        }
    }

    private var completionScene: some View {
        timeline(every: 0.10) { t in
            completionCanvas(t: t)
        }
    }

    private func completionCanvas(t: Double) -> some View {
        let cycleDuration: Double = 2.05
        let cycle = t.truncatingRemainder(dividingBy: cycleDuration)
        let pct = CGFloat(cycle / cycleDuration)
        let mascotPct = min(1, pct / 0.58)
        let badgePct = max(0, min(1, (pct - 0.54) / 0.46))
        let jumpPhase = mascotPct * 3.0
        let jumpLocal = jumpPhase.truncatingRemainder(dividingBy: 1.0)
        let hop = -sin(jumpLocal * .pi) * (2.05 + mascotPct * 0.55)
        let disappear = agentIslandMascotLerp([(0, 1), (0.78, 1), (1, 0)], at: mascotPct)
        let shrink = agentIslandMascotLerp([(0, 1), (0.78, 1), (1, 0.18)], at: mascotPct)
        let headNod = CGFloat(sin(Double(jumpPhase) * .pi * 2) * 0.18)
        let eyePulse = 1.04 + CGFloat(sin(Double(jumpPhase) * .pi * 2)) * 0.07

        return Canvas(rendersAsynchronously: true) { c, sz in
            let v = V(sz)
            if mascotPct < 1 {
                let dy = hop
                drawSprite(
                    c,
                    v: v,
                    dy: dy,
                    scaleX: shrink * (1.0 + max(0, dy) * 0.035),
                    scaleY: shrink * (1.0 - max(0, dy) * 0.025),
                    opacity: Double(disappear),
                    eyeScale: eyePulse,
                    eyeOpacity: 1,
                    eyeYOffset: 0.02,
                    angle: headNod
                )
            }
            if badgePct > 0 {
                drawCompletionBadge(c, v: v, pct: badgePct)
            }
        }
    }
}

struct RunningMascotIcon: View {
    let skin: String
    let state: AgentIslandMascotAnimationState
    let size: CGFloat
    let namespace: Namespace.ID

    var body: some View {
        AgentIslandMascotView(skin: skin, state: state, size: size)
            .frame(width: size, height: size)
            .matchedGeometryEffect(id: "agent-island-running-mascot", in: namespace)
    }
}

public struct AgentIslandMascotView: View {
    public let skin: String
    public let state: AgentIslandMascotAnimationState
    public let size: CGFloat

    public init(skin: String, state: AgentIslandMascotAnimationState, size: CGFloat) {
        self.skin = skin
        self.state = state
        self.size = size
    }

    public var body: some View {
        if let config = AgentIslandMascotCatalog.spriteConfig(for: skin) {
            SpriteMascotView(size: size, state: state, config: config)
        } else {
            PululuMascotView(size: size, state: state)
        }
    }
}
