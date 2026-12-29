import SwiftUI
import UIKit

enum ArtisanWork: String, Sendable {
    case digging
    case distilling
    case carving
    case writing
    case recording
    case assembling
}

struct ArtisanStep: Identifiable, Sendable {
    let id: String
    let work: ArtisanWork
    let label: String
    let duration: TimeInterval

    static func analysis(isPDF: Bool, isYouTube: Bool) -> [ArtisanStep] {
        if isPDF {
            return [
                ArtisanStep(id: "dig", work: .digging, label: L("Excavating PDF pages…"), duration: 4.5),
                ArtisanStep(id: "distill", work: .distilling, label: L("Distilling key insights…"), duration: 9.0),
                ArtisanStep(id: "carve", work: .carving, label: L("Carving the structured brief…"), duration: 60.0),
            ]
        }
        if isYouTube {
            return [
                ArtisanStep(id: "dig", work: .digging, label: L("Digging into the transcript…"), duration: 3.0),
                ArtisanStep(id: "distill", work: .distilling, label: L("Distilling key insights…"), duration: 5.5),
                ArtisanStep(id: "carve", work: .carving, label: L("Carving summary & chapters…"), duration: 30.0),
            ]
        }
        return [
            ArtisanStep(id: "dig", work: .digging, label: L("Reading the article…"), duration: 3.0),
            ArtisanStep(id: "distill", work: .distilling, label: L("Distilling key insights…"), duration: 5.5),
            ArtisanStep(id: "carve", work: .carving, label: L("Carving the structured brief…"), duration: 30.0),
        ]
    }

    static var projectSummary: [ArtisanStep] {
        [
            ArtisanStep(id: "dig", work: .digging, label: L("Gathering project briefs…"), duration: 3.5),
            ArtisanStep(id: "distill", work: .distilling, label: L("Distilling common themes…"), duration: 6.5),
            ArtisanStep(id: "carve", work: .carving, label: L("Carving the combined summary…"), duration: 30.0),
        ]
    }
}

/// Small violet animated character performing work aligned with the current stage.
/// Uses TimelineView + Canvas and respects Reduce Motion.
struct VioletArtisanView: View {
    let work: ArtisanWork
    var size: CGFloat = 42
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let brightViolet = Color(hex: 0x7C4DFF)
    private let lavenderChip = Color(hex: 0xA78BFA)

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { timeline in
            let t = reduceMotion ? 0.0 : timeline.date.timeIntervalSinceReferenceDate
            Canvas { ctx, canvasSize in
                let scale = min(canvasSize.width, canvasSize.height) / 64.0
                ctx.scaleBy(x: scale, y: scale)

                let bobPeriod = work == .distilling ? 1.8 : (work == .recording ? 0.8 : 1.2)
                let bob = sin(t * (2 * .pi / bobPeriod)) * 1.6

                // Halo & ground shadow
                ctx.fill(Path(ellipseIn: CGRect(x: 10, y: 14, width: 44, height: 44)), with: .color(Theme.violetBackground))
                ctx.fill(Path(ellipseIn: CGRect(x: 16, y: 50.5, width: 32, height: 7)), with: .color(Theme.accent.opacity(0.14)))

                // Character body (bobs gently)
                var bodyCtx = ctx
                bodyCtx.translateBy(x: 0, y: bob)

                // Torso
                let torso = Path(roundedRect: CGRect(x: 20, y: 34, width: 16, height: 16), cornerRadius: 7)
                bodyCtx.fill(torso, with: .color(Theme.accent))
                // Feet
                bodyCtx.fill(Path(ellipseIn: CGRect(x: 20.5, y: 49.3, width: 7, height: 4.4)), with: .color(Theme.accentInk))
                bodyCtx.fill(Path(ellipseIn: CGRect(x: 28.5, y: 49.3, width: 7, height: 4.4)), with: .color(Theme.accentInk))
                // Head
                bodyCtx.fill(Path(ellipseIn: CGRect(x: 18.5, y: 14.5, width: 19, height: 19)), with: .color(Theme.accent))
                // Brow sheen
                var sheen = Path()
                sheen.move(to: CGPoint(x: 22, y: 20))
                sheen.addQuadCurve(to: CGPoint(x: 33.2, y: 19.4), control: CGPoint(x: 27.5, y: 16.8))
                bodyCtx.stroke(sheen, with: .color(.white.opacity(0.42)), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                // Eyes
                bodyCtx.fill(Path(ellipseIn: CGRect(x: 25.1, y: 23.1, width: 2.8, height: 2.8)), with: .color(.white))
                bodyCtx.fill(Path(ellipseIn: CGRect(x: 30.1, y: 23.1, width: 2.8, height: 2.8)), with: .color(.white))
                // Smile
                var smile = Path()
                smile.move(to: CGPoint(x: 26.5, y: 28.2))
                smile.addQuadCurve(to: CGPoint(x: 31.5, y: 28.2), control: CGPoint(x: 29, y: 30.4))
                bodyCtx.stroke(smile, with: .color(.white), style: StrokeStyle(lineWidth: 1.4, lineCap: .round))

                // Stage-specific props
                switch work {
                case .digging:
                    drawDigging(ctx: ctx, t: t)
                case .distilling:
                    drawDistilling(ctx: ctx, t: t)
                case .carving:
                    drawCarving(ctx: ctx, t: t)
                case .writing:
                    drawWriting(ctx: ctx, t: t)
                case .recording:
                    drawRecording(ctx: ctx, t: t)
                case .assembling:
                    drawAssembling(ctx: ctx, t: t)
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private func drawDigging(ctx: GraphicsContext, t: Double) {
        // Mound
        var mound = Path()
        mound.move(to: CGPoint(x: 38, y: 52))
        mound.addQuadCurve(to: CGPoint(x: 54, y: 52), control: CGPoint(x: 46, y: 42))
        mound.closeSubpath()
        ctx.fill(mound, with: .color(Theme.violetBorder))

        // Pickaxe swing
        let phase = t.truncatingRemainder(dividingBy: 0.95) / 0.95
        let angleDeg = phase < 0.45 ? (-28 + (phase / 0.45) * 50) : (22 - ((phase - 0.45) / 0.55) * 50)
        var toolCtx = ctx
        toolCtx.translateBy(x: 33, y: 38)
        toolCtx.rotate(by: .degrees(angleDeg))
        toolCtx.translateBy(x: -33, y: -38)

        var handle = Path()
        handle.move(to: CGPoint(x: 33, y: 38))
        handle.addLine(to: CGPoint(x: 48, y: 29))
        toolCtx.stroke(handle, with: .color(Theme.accentInk), style: StrokeStyle(lineWidth: 2.6, lineCap: .round))

        var blade = Path()
        blade.move(to: CGPoint(x: 44, y: 24))
        blade.addQuadCurve(to: CGPoint(x: 52.5, y: 33.2), control: CGPoint(x: 50, y: 26))
        toolCtx.stroke(blade, with: .color(brightViolet), style: StrokeStyle(lineWidth: 3.2, lineCap: .round))

        // Dirt specks
        for i in 0..<3 {
            let p = ((t + Double(i) * 0.08).truncatingRemainder(dividingBy: 0.95)) / 0.95
            let alpha = p > 0.35 ? max(0, 1 - (p - 0.35) / 0.65) : 0
            let dx = Double(i) * 2.5 + p * 6
            let dy = -p * 11
            ctx.fill(
                Path(ellipseIn: CGRect(x: 43 + dx, y: 42 + dy, width: 3, height: 3)),
                with: .color(brightViolet.opacity(alpha))
            )
        }
    }

    private func drawDistilling(ctx: GraphicsContext, t: Double) {
        // Reaching arm
        var arm = Path()
        arm.move(to: CGPoint(x: 34, y: 39))
        arm.addLine(to: CGPoint(x: 41, y: 40.5))
        ctx.stroke(arm, with: .color(Theme.accent), style: StrokeStyle(lineWidth: 3.4, lineCap: .round))

        // Flask glass
        var flask = Path()
        flask.move(to: CGPoint(x: 44, y: 33))
        flask.addLine(to: CGPoint(x: 44, y: 40))
        flask.addLine(to: CGPoint(x: 37.8, y: 50.6))
        flask.addQuadCurve(to: CGPoint(x: 39.7, y: 54), control: CGPoint(x: 37, y: 53.5))
        flask.addLine(to: CGPoint(x: 52.3, y: 54))
        flask.addQuadCurve(to: CGPoint(x: 54.2, y: 50.6), control: CGPoint(x: 55, y: 53.5))
        flask.addLine(to: CGPoint(x: 48, y: 40))
        flask.addLine(to: CGPoint(x: 48, y: 33))
        ctx.fill(flask, with: .color(.white.opacity(0.9)))
        ctx.stroke(flask, with: .color(Theme.accentInk), style: StrokeStyle(lineWidth: 1.8, lineJoin: .round))

        // Bubbling violet liquid
        var liquid = Path()
        liquid.move(to: CGPoint(x: 41.2, y: 46))
        liquid.addLine(to: CGPoint(x: 38.6, y: 50.6))
        liquid.addLine(to: CGPoint(x: 53.4, y: 50.6))
        liquid.addLine(to: CGPoint(x: 50.8, y: 46))
        liquid.closeSubpath()
        ctx.fill(liquid, with: .color(brightViolet))

        // Rim
        var rim = Path()
        rim.move(to: CGPoint(x: 42.5, y: 33))
        rim.addLine(to: CGPoint(x: 49.5, y: 33))
        ctx.stroke(rim, with: .color(Theme.accentInk), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))

        // Rising bubbles
        for i in 0..<3 {
            let p = ((t + Double(i) * 0.45).truncatingRemainder(dividingBy: 1.5)) / 1.5
            let alpha = p < 0.3 ? p / 0.3 : max(0, 1 - (p - 0.3) / 0.7)
            let bx = i == 1 ? 49.5 : 45.5 + Double(i) * 0.6
            let by = 31 - p * 14
            let r = 2.2 - p * 0.9
            ctx.fill(Path(ellipseIn: CGRect(x: bx - r, y: by - r, width: r * 2, height: r * 2)), with: .color(brightViolet.opacity(alpha)))
        }
    }

    private func drawCarving(ctx: GraphicsContext, t: Double) {
        // Stone tablet
        let tablet = Path(roundedRect: CGRect(x: 40, y: 29, width: 15, height: 23), cornerRadius: 3)
        ctx.fill(tablet, with: .color(Theme.violetBorder))
        for y in [35.0, 40.0, 45.0] {
            var line = Path()
            line.move(to: CGPoint(x: 43.5, y: y))
            line.addLine(to: CGPoint(x: y == 40 ? 49.5 : 51.5, y: y))
            ctx.stroke(line, with: .color(Theme.accentInk.opacity(0.45)), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
        }

        // Mallet tap
        let phase = t.truncatingRemainder(dividingBy: 0.72) / 0.72
        let angleDeg = phase < 0.45 ? (-18 + (phase / 0.45) * 32) : (14 - ((phase - 0.45) / 0.55) * 32)
        var toolCtx = ctx
        toolCtx.translateBy(x: 33, y: 39)
        toolCtx.rotate(by: .degrees(angleDeg))
        toolCtx.translateBy(x: -33, y: -39)
        var handle = Path()
        handle.move(to: CGPoint(x: 33, y: 39))
        handle.addLine(to: CGPoint(x: 40, y: 31))
        toolCtx.stroke(handle, with: .color(Theme.accentInk), style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
        toolCtx.fill(Path(roundedRect: CGRect(x: 36.5, y: 27, width: 7.5, height: 4.6), cornerRadius: 1.4), with: .color(brightViolet))

        // Flying stone chips
        for i in 0..<2 {
            let p = ((t + Double(i) * 0.1).truncatingRemainder(dividingBy: 0.72)) / 0.72
            let alpha = p > 0.3 ? max(0, 1 - (p - 0.3) / 0.7) : 0
            let cx = 46.0 + Double(i) * 4 + p * 6
            let cy = 26.0 - p * 8
            ctx.fill(Path(roundedRect: CGRect(x: cx, y: cy, width: 2.6, height: 2.6), cornerRadius: 0.5), with: .color(lavenderChip.opacity(alpha)))
        }
    }

    private func drawWriting(ctx: GraphicsContext, t: Double) {
        let scroll = Path(roundedRect: CGRect(x: 39, y: 34, width: 16, height: 17), cornerRadius: 2.5)
        ctx.fill(scroll, with: .color(Theme.violetBorder))
        for (i, w) in [(39.0, 9.5), (43.5, 7.0)] {
            var line = Path()
            line.move(to: CGPoint(x: 42, y: i))
            line.addLine(to: CGPoint(x: 42 + w, y: i))
            ctx.stroke(line, with: .color(brightViolet), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
        }
        let dx = sin(t * 6.5) * 2.5
        let dy = cos(t * 6.5) * 1.1
        var quill = Path()
        quill.move(to: CGPoint(x: 41 + dx, y: 37 + dy))
        quill.addLine(to: CGPoint(x: 50 + dx, y: 24 + dy))
        ctx.stroke(quill, with: .color(brightViolet), style: StrokeStyle(lineWidth: 2.6, lineCap: .round))
    }

    private func drawRecording(ctx: GraphicsContext, t: Double) {
        ctx.fill(Path(roundedRect: CGRect(x: 43, y: 29, width: 7, height: 12), cornerRadius: 3.5), with: .color(brightViolet))
        var stand = Path()
        stand.move(to: CGPoint(x: 46.5, y: 42.5))
        stand.addLine(to: CGPoint(x: 46.5, y: 51.5))
        stand.move(to: CGPoint(x: 42, y: 51.5))
        stand.addLine(to: CGPoint(x: 51, y: 51.5))
        ctx.stroke(stand, with: .color(Theme.accentInk), style: StrokeStyle(lineWidth: 2, lineCap: .round))

        for i in 0..<2 {
            let p = ((t + Double(i) * 0.28).truncatingRemainder(dividingBy: 1.1)) / 1.1
            let alpha = p < 0.35 ? p / 0.35 : max(0, 1 - (p - 0.35) / 0.65)
            let x = 53.0 + Double(i) * 3.4
            let spread = 4.0 + Double(i) * 2.2
            var wave = Path()
            wave.move(to: CGPoint(x: x, y: 35 - spread))
            wave.addQuadCurve(to: CGPoint(x: x, y: 35 + spread), control: CGPoint(x: x + 3.2, y: 35))
            ctx.stroke(wave, with: .color(brightViolet.opacity(alpha)), style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
        }
    }

    private func drawAssembling(ctx: GraphicsContext, t: Double) {
        for i in 0..<3 {
            let h = 10 + (sin(t * 7.0 + Double(i) * 1.4) * 0.5 + 0.5) * 12
            let x = 40.0 + Double(i) * 5.4
            let rect = CGRect(x: x, y: 50 - h, width: 3.4, height: h)
            ctx.fill(Path(roundedRect: rect, cornerRadius: 1.7), with: .color(i == 1 ? brightViolet : Theme.accent))
        }
    }
}

/// Step-by-step progress card featuring the animated violet character.
struct ArtisanProgressView: View {
    let steps: [ArtisanStep]
    var size: CGFloat = 42
    @State private var index = 0

    var body: some View {
        let current = steps[min(index, max(0, steps.count - 1))]
        HStack(spacing: 10) {
            VioletArtisanView(work: current.work, size: size)
            VStack(alignment: .leading, spacing: 5) {
                Text(current.label)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.accentInk)
                    .id(current.id)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                if steps.count > 1 {
                    HStack(spacing: 5) {
                        ForEach(Array(steps.enumerated()), id: \.element.id) { i, _ in
                            Capsule()
                                .fill(i <= index ? Theme.accent : Theme.violetBorder)
                                .frame(width: i == index ? 16 : 6, height: 6)
                                .animation(.easeOut(duration: 0.22), value: index)
                        }
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Theme.violetBackground, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.violetBorder))
        .task(id: steps.map(\.id).joined()) {
            index = 0
            for i in 0..<(steps.count - 1) {
                let ns = UInt64(steps[i].duration * 1_000_000_000)
                try? await Task.sleep(nanoseconds: ns)
                if Task.isCancelled { return }
                withAnimation(.easeOut(duration: 0.25)) {
                    index = i + 1
                }
            }
        }
    }
}

/// Tiered spark burst overlay for completion moments.
struct SparkBurstView: View {
    enum Tier { case subtle, celebration }

    @Binding var isActive: Bool
    var tier: Tier = .celebration
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var progress: CGFloat = 0

    private let palette: [Color] = [
        Theme.accent,
        Color(hex: 0x7C4DFF),
        Color(hex: 0xC4B5FD),
        Color(hex: 0xF59E0B),
        Color(hex: 0x10B981),
        Color(hex: 0xF43F5E),
    ]

    var body: some View {
        ZStack {
            if isActive && !reduceMotion {
                let count = tier == .subtle ? 10 : 20
                let radius: CGFloat = tier == .subtle ? 36 : 68
                ForEach(0..<count, id: \.self) { i in
                    let angle = (2 * .pi / Double(count)) * Double(i)
                    let dist = radius * (i % 3 == 0 ? 1.0 : (i % 3 == 1 ? 0.78 : 0.62))
                    let color = tier == .subtle ? (i % 2 == 0 ? Theme.accent : Color(hex: 0x7C4DFF)) : palette[i % palette.count]
                    Circle()
                        .fill(color)
                        .frame(width: i % 2 == 0 ? 6 : 4, height: i % 2 == 0 ? 6 : 4)
                        .offset(
                            x: CGFloat(cos(angle) * dist) * progress,
                            y: CGFloat(sin(angle) * dist) * progress
                        )
                        .scaleEffect(progress < 0.25 ? 0.5 + progress * 2.5 : max(0.15, 1.15 - progress))
                        .opacity(progress < 0.2 ? Double(progress * 5) : max(0, Double(1 - (progress - 0.2) / 0.8)))
                }
            }
        }
        .allowsHitTesting(false)
        .onChange(of: isActive) { _, active in
            guard active else { return }
            if tier == .subtle {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            } else {
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            }
            if reduceMotion {
                isActive = false
                return
            }
            progress = 0
            withAnimation(.easeOut(duration: tier == .subtle ? 0.65 : 1.0)) {
                progress = 1
            }
            Task { @MainActor in
                let ms: UInt64 = tier == .subtle ? 700_000_000 : 1_050_000_000
                try? await Task.sleep(nanoseconds: ms)
                isActive = false
                progress = 0
            }
        }
    }
}
