import CoreGraphics
import Foundation

// HC-1a — the smart home plan: one JSON document describes the home.
//
// The schema follows `0xProbabillity/house-control` (MIT; see NOTICE) so a plan written there opens
// here and the other way round: everything is in metres, seen from above, `x` grows east and `z`
// south, and every angle is in degrees. Lamps are `lights`, air conditioners are `acs`, and a door or
// a window is an `openings` entry rather than its own array.
//
// The deck and the notch draw from this one document, so swapping the file swaps the home. Nothing
// here polls or draws: it is a value, dual-compiled into the app and the tests.

/// A point on the floor, in metres. Encoded as the two-element array the plan format uses (`[x, z]`),
/// so a plan authored by hand — or by the reference app — decodes exactly as written.
struct SmartHomePoint: Codable, Equatable, Sendable {
    var x: Double
    var z: Double

    init(_ x: Double, _ z: Double) {
        self.x = x
        self.z = z
    }

    init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        x = try container.decode(Double.self)
        z = try container.decode(Double.self)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.unkeyedContainer()
        try container.encode(x)
        try container.encode(z)
    }

    var cgPoint: CGPoint { CGPoint(x: x, y: z) }
}

/// A floor of a home on several levels. A single-storey plan leaves `levels` empty.
struct SmartHomeLevel: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var name: String
    var wallHeight: Double?
}

/// A rectangular room. `rect` is `[x, z, width, depth]` in metres.
struct SmartHomeRoom: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var name: String
    var rect: [Double]
    /// Floor material (`oak`, `tile`, …). Free-form: the renderer only uses it as a shade hint.
    var floor: String?
    /// The `SmartHomeLevel` this room is on. Nil on a single-storey plan, and on a room an older plan
    /// never assigned: such a room belongs to the first level.
    var level: String?

    var x: Double { rect.count > 0 ? rect[0] : 0 }
    var z: Double { rect.count > 1 ? rect[1] : 0 }
    var width: Double { rect.count > 2 ? rect[2] : 4 }
    var depth: Double { rect.count > 3 ? rect[3] : 4 }

    var center: SmartHomePoint { SmartHomePoint(x + width / 2, z + depth / 2) }

    /// The room in plan coordinates (x → right, z → down), which is also a `CGRect`'s own order.
    var frame: CGRect { CGRect(x: x, y: z, width: width, height: depth) }
}

/// A door or a window: a hole in the wall from `from` to `to`, both on the floor plan.
struct SmartHomeOpening: Codable, Equatable, Sendable {
    /// `door` or `window`.
    var type: String
    var from: SmartHomePoint
    var to: SmartHomePoint
    /// Window sill and head heights, in metres above the floor.
    var sill: Double?
    var head: Double?

    var isWindow: Bool { type == "window" }
}

/// A piece of furniture. `size` is `[width, depth]`; `width` alone is enough for a sofa or a table.
struct SmartHomeFurniture: Codable, Equatable, Sendable {
    var type: String
    var pos: SmartHomePoint
    var rot: Double?
    var width: Double?
    var size: [Double]?
    var color: String?

    var widthMetres: Double { size?.first ?? width ?? 1 }
    var depthMetres: Double { size?.count == 2 ? size?[1] ?? 1 : widthMetres * 0.6 }
}

/// A lamp. `pos` places it on the floor plan and `y` lifts it (a TV backlight sits at 1.05 m).
struct SmartHomeLightSpec: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var name: String
    var room: String
    /// `ceiling`, `floor`, `strip` or `desk`. Free-form: it only picks the glyph.
    var type: String?
    var pos: SmartHomePoint
    var y: Double?
    var rot: Double?
    var length: Double?
    /// `brightness`, `temp` and `color`, as in the plan format.
    var capabilities: [String]?
    var color: String?

    var capabilitiesSet: Set<String> { Set(capabilities ?? ["brightness"]) }
}

/// An air conditioner, mounted on a wall.
struct SmartHomeACSpec: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var name: String
    var room: String
    /// `north`, `south`, `east` or `west`.
    var wall: String?
    var pos: SmartHomePoint
    var y: Double?
}

/// One lamp's part of a scene: any field left out is untouched.
struct SmartHomeLightChange: Codable, Equatable, Sendable {
    var on: Bool?
    var brightness: Double?
    var color: String?
}

/// One air conditioner's part of a scene.
struct SmartHomeACChange: Codable, Equatable, Sendable {
    var on: Bool?
    var target: Double?
}

/// A scene ("Cozy", "Movie", "Night"): what every lamp and AC should do, in one tap.
///
/// The `"*"` key means every device of that kind, and a specific id laid over it wins — the same
/// rule the reference plan uses, so a hand-written scene keeps its meaning.
struct SmartHomeSceneSpec: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var name: String
    /// A glyph hint (`film`, `moon`, …); the UI falls back to a generic one.
    var icon: String?
    var lights: [String: SmartHomeLightChange]
    var acs: [String: SmartHomeACChange]
}

/// The default view. Walls facing the camera are cut away, so the azimuth decides which side is open.
struct SmartHomeCamera: Codable, Equatable, Sendable {
    var azimuth: Double = 34
    var elevation: Double = 47
}

/// A whole home.
struct SmartHomePlan: Codable, Equatable, Sendable {
    var name: String = String(localized: "Home")
    var wallHeight: Double = 2.6
    var interiorWallHeight: Double = 1.25
    /// Used to estimate a room's temperature when an AC has no sensor of its own.
    var outdoorTemp: Double = 27
    var camera: SmartHomeCamera = SmartHomeCamera()
    var levels: [SmartHomeLevel] = []
    var rooms: [SmartHomeRoom] = []
    var openings: [SmartHomeOpening] = []
    var furniture: [SmartHomeFurniture] = []
    var lights: [SmartHomeLightSpec] = []
    var acs: [SmartHomeACSpec] = []
    var scenes: [SmartHomeSceneSpec] = []

    init() {}

    /// Tolerant decoding: a plan that leaves out `levels`, `furniture` or any other optional section
    /// still opens, because the format treats every section but the rooms as optional.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? String(localized: "Home")
        wallHeight = try container.decodeIfPresent(Double.self, forKey: .wallHeight) ?? 2.6
        interiorWallHeight = try container.decodeIfPresent(Double.self, forKey: .interiorWallHeight) ?? 1.25
        outdoorTemp = try container.decodeIfPresent(Double.self, forKey: .outdoorTemp) ?? 27
        camera = try container.decodeIfPresent(SmartHomeCamera.self, forKey: .camera) ?? SmartHomeCamera()
        levels = try container.decodeIfPresent([SmartHomeLevel].self, forKey: .levels) ?? []
        rooms = try container.decodeIfPresent([SmartHomeRoom].self, forKey: .rooms) ?? []
        openings = try container.decodeIfPresent([SmartHomeOpening].self, forKey: .openings) ?? []
        furniture = try container.decodeIfPresent([SmartHomeFurniture].self, forKey: .furniture) ?? []
        lights = try container.decodeIfPresent([SmartHomeLightSpec].self, forKey: .lights) ?? []
        acs = try container.decodeIfPresent([SmartHomeACSpec].self, forKey: .acs) ?? []
        scenes = try container.decodeIfPresent([SmartHomeSceneSpec].self, forKey: .scenes) ?? []
    }

    func room(_ id: String) -> SmartHomeRoom? { rooms.first { $0.id == id } }
    func light(_ id: String) -> SmartHomeLightSpec? { lights.first { $0.id == id } }
    func scene(_ id: String) -> SmartHomeSceneSpec? { scenes.first { $0.id == id } }

    func lights(in roomID: String) -> [SmartHomeLightSpec] { lights.filter { $0.room == roomID } }
    func airConditioners(in roomID: String) -> [SmartHomeACSpec] { acs.filter { $0.room == roomID } }

    /// The smallest floor rectangle that holds every room, so a camera can frame the home.
    var floorBounds: CGRect {
        guard let first = rooms.first?.frame else { return CGRect(x: 0, y: 0, width: 8, height: 6) }
        return rooms.dropFirst().reduce(first) { $0.union($1.frame) }
    }
}

// MARK: - The demo home

extension SmartHomePlan {
    /// The home a fresh install shows before anything is paired: three rooms, four lamps, one AC and
    /// the three scenes the plan promises. Simulated devices make it work with no hardware.
    ///
    /// Names go through the string catalog so the demo is not English-only; room and scene names from
    /// an imported plan are data and stay exactly as the author wrote them.
    static var demo: SmartHomePlan {
        var plan = SmartHomePlan()
        plan.name = String(localized: "Demo Home")
        plan.camera = SmartHomeCamera(azimuth: 34, elevation: 47)
        plan.rooms = [
            SmartHomeRoom(id: "living", name: String(localized: "Living Room"),
                          rect: [0, 0, 6.4, 4.6], floor: "oak"),
            SmartHomeRoom(id: "kitchen", name: String(localized: "Kitchen"),
                          rect: [6.4, 0, 2.8, 3.2], floor: "tile"),
            SmartHomeRoom(id: "bedroom", name: String(localized: "Bedroom"),
                          rect: [0, 4.6, 4.2, 3.4], floor: "oak")
        ]
        plan.openings = [
            SmartHomeOpening(type: "door", from: SmartHomePoint(6.4, 1.0), to: SmartHomePoint(6.4, 1.9),
                             sill: nil, head: nil),
            SmartHomeOpening(type: "window", from: SmartHomePoint(0, 1.0), to: SmartHomePoint(0, 2.6),
                             sill: 0.85, head: 2.1),
            SmartHomeOpening(type: "door", from: SmartHomePoint(4.2, 4.6), to: SmartHomePoint(5.2, 4.6),
                             sill: nil, head: nil)
        ]
        plan.furniture = [
            SmartHomeFurniture(type: "sofa", pos: SmartHomePoint(3.9, 2.4), rot: -90,
                               width: 2.5, size: nil, color: "#8b93a7"),
            SmartHomeFurniture(type: "rug", pos: SmartHomePoint(2.6, 2.4), rot: nil,
                               width: nil, size: [2.4, 1.6], color: "#3b4252"),
            SmartHomeFurniture(type: "table", pos: SmartHomePoint(3.9, 0.9), rot: nil,
                               width: nil, size: [1.4, 0.8], color: "#5b4a3a")
        ]
        plan.lights = [
            SmartHomeLightSpec(id: "living.main", name: String(localized: "Ceiling Light"),
                               room: "living", type: "ceiling", pos: SmartHomePoint(2.9, 2.3), y: nil,
                               rot: nil, length: nil, capabilities: ["brightness", "temp"], color: nil),
            SmartHomeLightSpec(id: "living.floor", name: String(localized: "Floor Lamp"),
                               room: "living", type: "floor", pos: SmartHomePoint(5.8, 0.6), y: nil,
                               rot: nil, length: nil, capabilities: ["brightness"], color: nil),
            SmartHomeLightSpec(id: "living.tv", name: String(localized: "TV Backlight"),
                               room: "living", type: "strip", pos: SmartHomePoint(0.13, 2.3), y: 1.05,
                               rot: 90, length: 1.5, capabilities: ["brightness", "color"], color: "#7b5cff"),
            SmartHomeLightSpec(id: "bedroom.lamp", name: String(localized: "Bedside Lamp"),
                               room: "bedroom", type: "desk", pos: SmartHomePoint(0.6, 6.8), y: nil,
                               rot: nil, length: nil, capabilities: ["brightness", "color"], color: "#ffb46b")
        ]
        plan.acs = [
            SmartHomeACSpec(id: "living.ac", name: String(localized: "Living AC"), room: "living",
                            wall: "west", pos: SmartHomePoint(0, 0.8), y: 2.2)
        ]
        plan.scenes = [
            SmartHomeSceneSpec(
                id: "cozy", name: String(localized: "Cozy"), icon: "flame",
                lights: ["*": SmartHomeLightChange(on: true, brightness: 0.55, color: nil),
                         "living.tv": SmartHomeLightChange(on: true, brightness: 0.35, color: "#ff9d5c")],
                acs: ["*": SmartHomeACChange(on: true, target: 23)]),
            SmartHomeSceneSpec(
                id: "movie", name: String(localized: "Movie"), icon: "film",
                lights: ["*": SmartHomeLightChange(on: false, brightness: nil, color: nil),
                         "living.tv": SmartHomeLightChange(on: true, brightness: 0.9, color: "#6a4cff")],
                acs: ["*": SmartHomeACChange(on: true, target: 23)]),
            SmartHomeSceneSpec(
                id: "night", name: String(localized: "Night"), icon: "moon",
                lights: ["*": SmartHomeLightChange(on: false, brightness: nil, color: nil),
                         "bedroom.lamp": SmartHomeLightChange(on: true, brightness: 0.25, color: "#ffb46b")],
                acs: ["*": SmartHomeACChange(on: false, target: 24)])
        ]
        return plan
    }
}

// MARK: - Levels (SH-7)

/// Multi-level editing as pure plan transforms. Lamps and ACs belong to a room and so to its level;
/// openings and furniture have no room, so they follow whichever level's rooms contain them.
extension SmartHomePlan {
    /// The level a room is drawn on: its own when that level exists, else the first one.
    func levelID(of room: SmartHomeRoom) -> String? {
        guard let first = levels.first else { return nil }
        if let id = room.level, levels.contains(where: { $0.id == id }) { return id }
        return first.id
    }

    /// The plan as seen on one level. A single-storey plan, or a nil/unknown level, is returned whole.
    func slice(level id: String?) -> SmartHomePlan {
        guard let id, levels.contains(where: { $0.id == id }) else { return self }
        var out = self
        out.rooms = rooms.filter { levelID(of: $0) == id }
        let roomIDs = Set(out.rooms.map(\.id))
        let frames = out.rooms.map { $0.frame.insetBy(dx: -0.15, dy: -0.15) }
        func inLevel(_ point: SmartHomePoint) -> Bool { frames.contains { $0.contains(point.cgPoint) } }
        out.lights = lights.filter { roomIDs.contains($0.room) }
        out.acs = acs.filter { roomIDs.contains($0.room) }
        out.openings = openings.filter { inLevel(SmartHomePoint(($0.from.x + $0.to.x) / 2, ($0.from.z + $0.to.z) / 2)) }
        out.furniture = furniture.filter { inLevel($0.pos) }
        return out
    }

    /// Adds a level and returns its id. The first call on a single-storey plan first wraps the existing
    /// rooms into "Level 1", so nothing the owner drew moves or disappears.
    @discardableResult
    mutating func addLevel(named name: String? = nil) -> String {
        if levels.isEmpty {
            levels = [SmartHomeLevel(id: "level-1", name: String(format: String(localized: "Level %lld"), 1), wallHeight: nil)]
            for index in rooms.indices { rooms[index].level = "level-1" }
        }
        var number = levels.count + 1
        while levels.contains(where: { $0.id == "level-\(number)" }) { number += 1 }
        let id = "level-\(number)"
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        levels.append(SmartHomeLevel(
            id: id, name: trimmed.isEmpty ? String(format: String(localized: "Level %lld"), levels.count + 1) : trimmed,
            wallHeight: nil))
        return id
    }

    mutating func renameLevel(_ id: String, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = levels.firstIndex(where: { $0.id == id }) else { return }
        levels[index].name = trimmed
    }

    /// Removes a level. Its rooms (and so their lamps and ACs) move to the first remaining level rather
    /// than being deleted; removing the last level returns the plan to single-storey.
    mutating func removeLevel(_ id: String) {
        guard levels.contains(where: { $0.id == id }) else { return }
        levels.removeAll { $0.id == id }
        let target = levels.first?.id
        for index in rooms.indices where rooms[index].level == id || target == nil {
            rooms[index].level = target
        }
    }

    /// Generates a non-colliding `prefix-N` identifier across deleted items.
    static func nextID(prefix: String, existing: [String]) -> String {
        let used = Set(existing)
        var number = 1
        while used.contains("\(prefix)-\(number)") { number += 1 }
        return "\(prefix)-\(number)"
    }
}
