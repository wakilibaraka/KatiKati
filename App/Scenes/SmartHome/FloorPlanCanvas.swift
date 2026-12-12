import SwiftUI

// HC-4 — the floor plan, drawn natively.
//
// A Canvas, not a render loop: it repaints when one of its inputs changes and otherwise does nothing,
// so a collapsed notch costs no CPU at all. Azimuth and elevation orbit the home, option-drag pans,
// pinch (or the zoom control) scales. The same view is the deck's editor canvas and the notch's
// miniature — only the bindings and the ink differ.

struct FloorPlanCanvas: View {
    let plan: SmartHomePlan
    let devices: [SmartHomeDevice]

    @Binding var azimuth: Double
    @Binding var elevation: Double
    @Binding var zoom: CGFloat
    @Binding var pan: CGSize

    var inkColor: Color = .primary
    var showsRoomLabels = true
    var showsDevicePins = true
    var interactive = true
    var selectedDeviceID: String?

    @State private var dragOriginAzimuth: Double?
    @State private var dragOriginElevation: Double?
    @State private var panOrigin: CGSize?
    @State private var zoomOrigin: CGFloat?

    var body: some View {
        GeometryReader { proxy in
            let projection = SmartHomeFloorPlanLayout.projection(
                for: plan, size: proxy.size, azimuth: azimuth, elevation: elevation,
                zoom: zoom, pan: pan)
            Canvas(opaque: false, rendersAsynchronously: false) { context, size in
                draw(in: &context, size: size, projection: projection)
            }
            .contentShape(Rectangle())
            .gesture(interactive ? orbitGesture : nil)
            .simultaneousGesture(interactive ? panGesture : nil)
            .simultaneousGesture(interactive ? zoomGesture : nil)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: plan.name))
        }
    }

    // MARK: - Gestures

    private var orbitGesture: some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                if dragOriginAzimuth == nil {
                    dragOriginAzimuth = azimuth
                    dragOriginElevation = elevation
                }
                let base = dragOriginAzimuth ?? azimuth
                let tilt = dragOriginElevation ?? elevation
                azimuth = base + Double(value.translation.width) * 0.35
                elevation = SmartHomeProjection.clamp(elevation: tilt - Double(value.translation.height) * 0.28)
            }
            .onEnded { _ in
                dragOriginAzimuth = nil
                dragOriginElevation = nil
            }
    }

    /// Option-drag (or a two-finger drag on a trackpad, which reports as one) moves the home instead of
    /// turning it.
    private var panGesture: some Gesture {
        DragGesture(minimumDistance: 2)
            .modifiers(.option)
            .onChanged { value in
                if panOrigin == nil { panOrigin = pan }
                let base = panOrigin ?? .zero
                pan = CGSize(width: base.width + value.translation.width,
                             height: base.height + value.translation.height)
            }
            .onEnded { _ in panOrigin = nil }
    }

    private var zoomGesture: some Gesture {
        MagnificationGesture()
            .onChanged { value in
                if zoomOrigin == nil { zoomOrigin = zoom }
                zoom = min(max((zoomOrigin ?? zoom) * value, 0.5), 3.5)
            }
            .onEnded { _ in zoomOrigin = nil }
    }

    // MARK: - Drawing

    private func draw(in context: inout GraphicsContext, size: CGSize, projection: SmartHomeProjection) {
        guard !plan.rooms.isEmpty, size.width > 4, size.height > 4 else { return }

        // Far rooms first, so a room in front covers the one behind it.
        let ordered = plan.rooms.sorted {
            projection.depth($0.center.x, $0.center.z) < projection.depth($1.center.x, $1.center.z)
        }

        for room in ordered {
            draw(room: room, in: &context, projection: projection)
        }
        for room in ordered {
            drawOpenings(of: room, in: &context, projection: projection)
            if showsRoomLabels { drawLabel(room: room, in: &context, projection: projection) }
        }
        for item in plan.furniture {
            draw(furniture: item, in: &context, projection: projection)
        }
        for airConditioner in plan.acs {
            draw(airConditioner: airConditioner, in: &context, projection: projection)
        }
        if showsDevicePins {
            for light in plan.lights {
                draw(light: light, in: &context, projection: projection)
            }
        }
    }

    private func draw(room: SmartHomeRoom, in context: inout GraphicsContext, projection: SmartHomeProjection) {
        let quad = projection.floorQuad(room)
        guard quad.count == 4 else { return }
        var floor = Path()
        floor.addLines(quad)
        floor.closeSubpath()
        let shade = room.floor == "tile" ? 0.055 : 0.075
        context.fill(floor, with: .color(inkColor.opacity(shade)))

        var wall = Path()
        wall.addLines(quad)
        wall.closeSubpath()
        context.stroke(wall, with: .color(inkColor.opacity(0.28)), lineWidth: 1.2)
    }

    private func drawOpenings(of room: SmartHomeRoom, in context: inout GraphicsContext,
                              projection: SmartHomeProjection) {
        for opening in plan.openings {
            let midpoint = SmartHomePoint((opening.from.x + opening.to.x) / 2,
                                         (opening.from.z + opening.to.z) / 2)
            guard room.frame.insetBy(dx: -0.3, dy: -0.3).contains(CGPoint(x: midpoint.x, y: midpoint.z))
            else { continue }
            var path = Path()
            path.move(to: projection.point(opening.from))
            path.addLine(to: projection.point(opening.to))
            if opening.isWindow {
                context.stroke(path, with: .color(inkColor.opacity(0.55)), lineWidth: 2.2)
            } else {
                // A door is a gap: the deck's own surface shows through the wall line.
                context.stroke(path, with: .color(inkColor.opacity(0.10)), lineWidth: 3)
            }
        }
    }

    private func drawLabel(room: SmartHomeRoom, in context: inout GraphicsContext,
                           projection: SmartHomeProjection) {
        let point = projection.point(room.center.x, room.center.z)
        let text = Text(verbatim: room.name.uppercased())
            .font(.system(size: 8, weight: .semibold))
            .foregroundStyle(inkColor.opacity(0.55))
        context.draw(text, at: CGPoint(x: point.x, y: point.y + 10), anchor: .top)
    }

    private func draw(furniture: SmartHomeFurniture, in context: inout GraphicsContext,
                      projection: SmartHomeProjection) {
        let halfWidth = furniture.widthMetres / 2
        let halfDepth = furniture.depthMetres / 2
        let angle = (furniture.rot ?? 0) * .pi / 180
        let corners = [(-halfWidth, -halfDepth), (halfWidth, -halfDepth),
                       (halfWidth, halfDepth), (-halfWidth, halfDepth)].map { corner -> CGPoint in
            let rx = corner.0 * cos(angle) - corner.1 * sin(angle)
            let rz = corner.0 * sin(angle) + corner.1 * cos(angle)
            return projection.point(furniture.pos.x + rx, furniture.pos.z + rz)
        }
        var path = Path()
        path.addLines(corners)
        path.closeSubpath()
        let color = furniture.color.flatMap { SmartHomeColor.components(hex: $0) }
        let fill = color.map { Color(red: $0.r, green: $0.g, blue: $0.b).opacity(0.45) }
            ?? inkColor.opacity(0.16)
        context.fill(path, with: .color(fill))
        context.stroke(path, with: .color(inkColor.opacity(0.12)), lineWidth: 0.6)
    }

    private func draw(airConditioner: SmartHomeACSpec, in context: inout GraphicsContext,
                      projection: SmartHomeProjection) {
        let device = devices.first { $0.planID == airConditioner.id }
        let isOn = device?.state.isOn ?? false
        let point = projection.point(airConditioner.pos.x, airConditioner.pos.z,
                                     y: airConditioner.y ?? 2.2)
        let size: CGFloat = 9
        let rect = CGRect(x: point.x - size / 2, y: point.y - size / 2, width: size, height: size)
        context.fill(Path(roundedRect: rect, cornerRadius: 2.5),
                     with: .color(isOn ? Color.cyan.opacity(0.85) : inkColor.opacity(0.22)))
        if isOn, let target = device?.state.targetTemperature {
            let text = Text(verbatim: "\(Int(target.rounded()))°")
                .font(.system(size: 7, weight: .bold))
                .foregroundStyle(inkColor.opacity(0.9))
            context.draw(text, at: CGPoint(x: point.x, y: point.y - size))
        }
    }

    private func draw(light: SmartHomeLightSpec, in context: inout GraphicsContext,
                      projection: SmartHomeProjection) {
        let device = devices.first { $0.planID == light.id }
        let isOn = device?.state.isOn ?? false
        let height = light.y ?? (light.type == "ceiling" ? 2.3 : 1.4)
        let point = projection.point(light.pos.x, light.pos.z, y: height)
        let tint = device?.state.colorHex.flatMap { SmartHomeColor.components(hex: $0) }
            .map { Color(red: $0.r, green: $0.g, blue: $0.b) }
            ?? light.color.flatMap { SmartHomeColor.components(hex: $0) }
                .map { Color(red: $0.r, green: $0.g, blue: $0.b) }
            ?? Color.accentColor

        if isOn {
            let radius = CGFloat(18 + (device?.state.brightness ?? 1) * 26)
            context.fill(
                Path(ellipseIn: CGRect(x: point.x - radius, y: point.y - radius,
                                       width: radius * 2, height: radius * 2)),
                with: .radialGradient(
                    Gradient(colors: [tint.opacity(0.55 * (device?.state.brightness ?? 1)),
                                      tint.opacity(0)]),
                    center: point, startRadius: 0, endRadius: radius))
        }

        let selected = selectedDeviceID == device?.id
        let dot: CGFloat = selected ? 6 : 4.2
        let ringColor = isOn ? tint : inkColor.opacity(0.35)
        context.fill(Path(ellipseIn: CGRect(x: point.x - dot, y: point.y - dot,
                                            width: dot * 2, height: dot * 2)),
                     with: .color(ringColor))
        if selected {
            context.stroke(Path(ellipseIn: CGRect(x: point.x - 9, y: point.y - 9, width: 18, height: 18)),
                           with: .color(Color.accentColor), lineWidth: 1.6)
        }
    }
}

extension Color {
    /// A plan colour (`#rrggbb`) as a SwiftUI colour. An unreadable string falls back to the secondary
    /// ink rather than to black, so a typo in a hand-written plan is visible instead of invisible.
    init(hexString: String) {
        guard let components = SmartHomeColor.components(hex: hexString) else {
            self = .secondary
            return
        }
        self = Color(red: components.r, green: components.g, blue: components.b)
    }

    /// Converts a SwiftUI color to `#rrggbb` in sRGB for `SmartHomeCommand.setColor`.
    var smartHomeHexString: String? {
        guard let srgb = NSColor(self).usingColorSpace(.sRGB) else { return nil }
        return SmartHomeColor.hex(r: Double(srgb.redComponent),
                                  g: Double(srgb.greenComponent),
                                  b: Double(srgb.blueComponent))
    }
}

/// The notch's floor plan: the same canvas, framed small and non-interactive so it can never spin or
/// accept a drag inside a 200 pt card.
struct FloorPlanMiniature: View {
    let plan: SmartHomePlan
    let devices: [SmartHomeDevice]
    var tint: Color = .white

    var body: some View {
        FloorPlanCanvas(plan: plan, devices: devices,
                        azimuth: .constant(plan.camera.azimuth),
                        elevation: .constant(max(plan.camera.elevation, 52)),
                        zoom: .constant(1.15), pan: .constant(.zero),
                        inkColor: tint, showsRoomLabels: false, interactive: false)
    }
}
