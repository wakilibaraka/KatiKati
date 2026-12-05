import CoreGraphics
import Foundation

// HC-1a — the floor plan projection, as arithmetic.
//
// Both surfaces draw from this: the deck's canvas and the notch's miniature are the same math at two
// sizes, and the editor drags pins with the inverse. Keeping it here (dual-compiled, no SwiftUI) means
// the projection is tested by numbers rather than by looking at a picture.
//
// The view is a 2.5D plan: azimuth spins the home around the vertical axis, elevation tilts it from a
// side view (0°) to a plan view (90°). Heights lift a pin up the screen, so a lamp at 1.05 m sits above
// its floor position without a 3D engine behind it.

struct SmartHomeProjection: Equatable, Sendable {
    /// Degrees. 0 looks straight down the north wall; 90 looks from the east.
    var azimuth: Double
    /// Degrees, clamped to 15…85 so the plan never collapses to a line or loses all depth.
    var elevation: Double
    /// Points per metre.
    var scale: CGFloat
    /// Where plan (0, 0) lands.
    var origin: CGPoint
    var size: CGSize

    /// The effective tilt, never outside 15…85. Clamped on the way in, so the value this struct holds
    /// is always the value it draws with — an orbit gesture cannot leave the plan edge-on.
    init(azimuth: Double, elevation: Double, scale: CGFloat, origin: CGPoint, size: CGSize) {
        self.azimuth = azimuth
        self.elevation = Self.clamp(elevation: elevation)
        self.scale = scale
        self.origin = origin
        self.size = size
    }

    static func clamp(elevation: Double) -> Double { min(max(elevation, 15), 85) }

    private var azimuthRadians: Double { azimuth * .pi / 180 }
    private var elevationSin: Double { sin(elevation * .pi / 180) }
    private var elevationCos: Double { cos(elevation * .pi / 180) }

    /// Rotates a floor position around the vertical axis and returns it in metres of screen space.
    private func rotated(_ x: Double, _ z: Double) -> (Double, Double) {
        let a = azimuthRadians
        return (x * cos(a) + z * sin(a), -x * sin(a) + z * cos(a))
    }

    func point(_ x: Double, _ z: Double, y: Double = 0) -> CGPoint {
        let (rx, rz) = rotated(x, z)
        return CGPoint(x: origin.x + CGFloat(rx) * scale,
                       y: origin.y + CGFloat(rz * elevationSin - y * elevationCos) * scale)
    }

    func point(_ point: SmartHomePoint, y: Double = 0) -> CGPoint {
        self.point(point.x, point.z, y: y)
    }

    /// Larger is nearer the viewer. The renderer draws in this order so a room in front covers the one
    /// behind it instead of the other way round.
    func depth(_ x: Double, _ z: Double) -> Double {
        rotated(x, z).1
    }

    /// The four corners of a room's floor, in draw order.
    func floorQuad(_ room: SmartHomeRoom) -> [CGPoint] {
        let x = room.x, z = room.z, w = room.width, d = room.depth
        return [point(x, z), point(x + w, z), point(x + w, z + d), point(x, z + d)]
    }

    func screenPoint(for position: SmartHomePoint, y: Double = 0) -> CGPoint {
        point(position.x, position.z, y: y)
    }

    // MARK: - Inverse

    /// The pre-image of a screen offset, so a drag can move a lamp in metres rather than in points.
    /// Returns nil when the view is degenerate (which the elevation clamp already prevents).
    func planOffset(forScreenDelta delta: CGSize) -> SmartHomePoint? {
        let base = point(0, 0)
        let east = point(1, 0)
        let south = point(0, 1)
        let b1 = CGPoint(x: east.x - base.x, y: east.y - base.y)
        let b2 = CGPoint(x: south.x - base.x, y: south.y - base.y)
        let determinant = b1.x * b2.y - b1.y * b2.x
        guard abs(determinant) > 0.0001 else { return nil }
        let dx = Double(delta.width), dy = Double(delta.height)
        let x = (dx * b2.y - dy * b2.x) / determinant
        let z = (b1.x * dy - b1.y * dx) / determinant
        return SmartHomePoint(x, z)
    }

    /// Where a screen point sits on the floor. Used by the editor to pick the room under a click.
    func planPoint(atScreen screen: CGPoint) -> SmartHomePoint? {
        planOffset(forScreenDelta: CGSize(width: screen.x - origin.x, height: screen.y - origin.y))
    }
}

enum SmartHomeFloorPlanLayout {
    /// The default framing: the whole home inside `size`, with a margin for a wall's thickness.
    static func projection(
        for plan: SmartHomePlan,
        size: CGSize,
        azimuth: Double? = nil,
        elevation: Double? = nil,
        zoom: CGFloat = 1,
        pan: CGSize = .zero
    ) -> SmartHomeProjection {
        let bounds = plan.floorBounds.isNull || plan.rooms.isEmpty
            ? CGRect(x: 0, y: 0, width: 8, height: 6)
            : plan.floorBounds
        let fitted = fit(bounds: bounds, size: size, azimuth: azimuth ?? plan.camera.azimuth,
                         elevation: elevation ?? plan.camera.elevation, zoom: zoom)
        var projection = fitted.projection
        projection.origin.x += pan.width
        projection.origin.y += pan.height
        return projection
    }

    /// Scale and origin that put `bounds` in the middle of `size`.
    static func fit(
        bounds: CGRect,
        size: CGSize,
        azimuth: Double,
        elevation: Double,
        zoom: CGFloat
    ) -> (projection: SmartHomeProjection, corners: [CGPoint]) {
        var unit = SmartHomeProjection(azimuth: azimuth, elevation: elevation, scale: 1,
                                       origin: .zero, size: size)
        let corners = [
            unit.point(Double(bounds.minX), Double(bounds.minY)),
            unit.point(Double(bounds.maxX), Double(bounds.minY)),
            unit.point(Double(bounds.maxX), Double(bounds.maxY)),
            unit.point(Double(bounds.minX), Double(bounds.maxY))
        ]
        let minX = corners.map(\.x).min() ?? 0
        let maxX = corners.map(\.x).max() ?? 1
        let minY = corners.map(\.y).min() ?? 0
        let maxY = corners.map(\.y).max() ?? 1
        let spanX = max(maxX - minX, 0.0001)
        let spanY = max(maxY - minY, 0.0001)
        let inset: CGFloat = 14
        let usable = CGSize(width: max(size.width - inset * 2, 1), height: max(size.height - inset * 2, 1))
        let scale = max(min(usable.width / spanX, usable.height / spanY) * max(zoom, 0.2), 0.0001)
        unit.scale = scale
        unit.origin = CGPoint(x: (size.width - spanX * scale) / 2 - minX * scale,
                              y: (size.height - spanY * scale) / 2 - minY * scale)
        return (unit, corners)
    }

    /// The room under a floor-plan point, topmost first so overlapping rooms answer the same way the
    /// renderer stacks them.
    static func room(at point: SmartHomePoint, in plan: SmartHomePlan) -> SmartHomeRoom? {
        plan.rooms
            .filter { $0.frame.contains(CGPoint(x: point.x, y: point.z)) }
            .max { lhs, rhs in
                let l = lhs.center, r = rhs.center
                return (l.x + l.z) < (r.x + r.z)
            }
    }
}
