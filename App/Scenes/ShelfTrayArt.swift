import SwiftUI

/// 中转格的图标画法：深色收纳袋 + 露出上沿的几张白纸（owner 2026-08-16 指定的参考图）。
///
/// **是矢量自绘，不是贴图。** 一来四档缩放都得清晰，二来参考图是一张来路不明的渲染图，
/// 本项目是公开发布的 GPL 应用，不能把别人的图标资源打进包里。所以这里照着那张图的
/// 结构重画：后板 + 三张纸 + 前袋，比例都是相对边长的归一化值，换尺寸不用重调。
///
/// 尺寸由调用方给（`ChipPillMetrics.bareIconVisibleSlot`），画满整个画布——外面的透明边距
/// 由调用方的槽位负责，和苹果的图标资源对齐。
struct ShelfTrayArt: View {
    let size: CGFloat
    /// 外部文件拖到格上时整体提亮。
    var lifted: Bool = false
    /// What is on the shelf: nothing (no papers), one item (one blank paper) or several (three written
    /// papers). `ShelfIconState.from(count:)`.
    var state: ShelfIconState = .stack
    var tint: Color = Color(white: 0.30)
    var arrival = 0

    var body: some View {
        ZStack {
            backPlate
            // Papers outside the pocket stay sharp; behind the glass they are a blurred, dimmer copy —
            // the frosted look of the reference. (Masked rather than drawn under a translucent fill, so
            // the sharp edges never show through the glass.)
            papers
                .mask {
                    ZStack {
                        Rectangle().fill(Color.black)
                        PocketShape().fill(Color.black).blendMode(.destinationOut)
                    }
                    .compositingGroup()
                }
            papers
                .blur(radius: size * 0.035)
                .opacity(0.55)
                .mask(PocketShape().fill(Color.black))
            DockDocumentArrival(trigger: arrival, size: size)
            frontPocket
        }
        .frame(width: size, height: size)
        .brightness(lifted ? 0.08 : 0)
    }

    // MARK: 后板

    private var backPlate: some View {
        RoundedRectangle(cornerRadius: size * 0.215, style: .continuous)
            .fill(LinearGradient(
                colors: [tint, tint.opacity(0.78)],
                startPoint: .top,
                endPoint: .bottom
            ))
    }

    // MARK: 纸

    /// Papers for the current state, clipped to the back plate so tilted corners can't poke out.
    @ViewBuilder private var papers: some View {
        ZStack {
            switch state {
            case .empty:
                EmptyView()
            case .onePaper:
                paper(offsetX: 0, offsetY: 0.010, rotation: -3, scale: 1, lines: false)
            case .stack:
                paper(offsetX: -0.085, offsetY: 0.010, rotation: -7, scale: 0.94, lines: true)
                paper(offsetX: 0.085, offsetY: 0.020, rotation: 7, scale: 0.94, lines: true)
                paper(offsetX: 0, offsetY: -0.005, rotation: 0, scale: 1, lines: true)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.215, style: .continuous))
    }

    private func paper(offsetX: CGFloat, offsetY: CGFloat, rotation: Double, scale: CGFloat, lines: Bool) -> some View {
        let width = size * 0.46 * scale
        let height = size * 0.56 * scale
        return RoundedRectangle(cornerRadius: size * 0.05, style: .continuous)
            .fill(LinearGradient(
                colors: [Color(white: 0.99), Color(white: 0.90)],
                startPoint: .top,
                endPoint: .bottom
            ))
            .overlay(alignment: .top) {
                // "Written" papers: a heavier title bar and two lighter lines, as in the reference.
                if lines {
                    VStack(alignment: .leading, spacing: size * 0.028) {
                        Capsule().fill(Color(white: 0.76)).frame(width: width * 0.72, height: size * 0.03)
                        Capsule().fill(Color(white: 0.84)).frame(width: width * 0.50, height: size * 0.022)
                        Capsule().fill(Color(white: 0.84)).frame(width: width * 0.60, height: size * 0.022)
                    }
                    .frame(width: width, alignment: .leading)
                    .padding(.leading, width * 0.14)
                    .padding(.top, height * 0.12)
                }
            }
            .frame(width: width, height: height)
            .rotationEffect(.degrees(rotation))
            // 纸的下半截被前袋盖住，所以整体上移：露出的只是上沿。
            .offset(x: size * offsetX, y: size * (offsetY - 0.10))
    }

    // MARK: 前袋

    /// 前袋是半透明的深灰，上沿是参考图里那道「左高右低再回收」的曲线。
    /// 半透明是关键：纸从它背后透出来一点，才有"装在袋子里"的层次。
    private var frontPocket: some View {
        ZStack {
            // Smoky glass: translucent so the blurred papers read through it.
            PocketShape()
                .fill(LinearGradient(
                    colors: [tint.opacity(0.68), tint],
                    startPoint: .topLeading,
                    endPoint: .bottom
                ))
            // A soft light edge along the rim.
            PocketShape()
                .stroke(LinearGradient(colors: [Color.white.opacity(0.35), Color.white.opacity(0.04)],
                                       startPoint: .top, endPoint: .bottom), lineWidth: max(0.5, size * 0.012))
        }
        .frame(width: size, height: size)
    }
}

/// 前袋轮廓。所有控制点都是归一化坐标（0…1 乘边长），照参考图的走向摆。
private struct PocketShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + w * x, y: rect.minY + h * y) }

        let radius = w * 0.19
        var path = Path()
        // 左上角起手，沿上沿向右：先平缓，再下探，最后略回收到右边。
        path.move(to: p(0.045, 0.345))
        path.addCurve(to: p(0.52, 0.395), control1: p(0.20, 0.300), control2: p(0.36, 0.345))
        path.addCurve(to: p(0.955, 0.455), control1: p(0.68, 0.445), control2: p(0.83, 0.505))
        // 右边下行 → 底部圆角 → 左边回到起点。
        path.addLine(to: p(0.955, 0.80))
        path.addQuadCurve(to: p(0.955 - radius / w, 0.955), control: p(0.955, 0.955))
        path.addLine(to: p(0.045 + radius / w, 0.955))
        path.addQuadCurve(to: p(0.045, 0.80), control: p(0.045, 0.955))
        path.closeSubpath()
        return path
    }
}


struct DockDocumentArrival: View {
    let trigger: Int
    let size: CGFloat
    var toss = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shouldMove = !reduceMotion
        Image(systemName: "doc.fill")
            .font(.system(size: size * 0.32, weight: .semibold))
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.35), radius: 1)
            .keyframeAnimator(initialValue: 1.0, trigger: trigger) { content, phase in
                content
                    .opacity(sin(.pi * phase))
                    .scaleEffect(shouldMove ? 1 - phase * 0.40 : 1)
                    .rotationEffect(.degrees(toss && shouldMove ? -35 + phase * 80 : 0))
                    .offset(
                        x: toss && shouldMove ? -size * 0.62 * (1 - phase) : 0,
                        y: shouldMove ? -size * (toss ? 0.85 * sin(.pi * phase) : 0.8 * (1 - phase)) : 0
                    )
            } keyframes: { _ in
                MoveKeyframe(0.0)
                LinearKeyframe(1.0, duration: shouldMove ? 0.44 : 0.24)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
