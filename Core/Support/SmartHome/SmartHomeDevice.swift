import Foundation

// HC-1a — the runtime device a provider reports, and the pure planner that turns a scene into the
// commands a provider can send.
//
// A device is deliberately separate from the plan: the plan says where a lamp is and which room owns
// it, the device says whether it is on and how bright. `planID` is the joins them, so a plan can be
// swapped without re-pairing hardware and a provider can report ids of its own (`hue:12`).
// Dual-compiled (App + Tests).

enum SmartHomeDeviceKind: String, Codable, CaseIterable, Sendable {
    case light
    case airConditioner
}

enum SmartHomeCapability: String, Codable, CaseIterable, Sendable {
    case brightness
    case color
    case temperature
}

/// What a device is doing right now. One struct for both kinds: a lamp ignores the temperatures and an
/// AC ignores the colour, which keeps every control and every scene change on one type.
struct SmartHomeDeviceState: Equatable, Sendable {
    var isOn: Bool = false
    /// 0…1, not 0…254: providers convert to their own scale at the edge.
    var brightness: Double = 1
    var colorHex: String?
    /// Celsius. `targetTemperature` is what the owner asked for, `currentTemperature` what the room reads.
    var targetTemperature: Double = 22
    var currentTemperature: Double?
    /// Relative humidity percentage (`0...100`) when the sensor reports it.
    var currentHumidity: Double? = nil

    static let off = SmartHomeDeviceState(isOn: false, brightness: 1, colorHex: nil,
                                          targetTemperature: 22, currentTemperature: nil,
                                          currentHumidity: nil)

    /// Ambient climate readout (`"24°"` or `"24° · 52%"`) when the device reports room sensors.
    var climateReadout: String? {
        var parts: [String] = []
        if let temp = currentTemperature {
            parts.append("\(Int(temp.rounded()))°")
        }
        if let humidity = currentHumidity {
            parts.append("\(Int(humidity.rounded()))%")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// A one-line summary for a collapsed pill, without a view.
    func summary(kind: SmartHomeDeviceKind) -> String? {
        guard isOn else { return nil }
        switch kind {
        case .light:
            return "\(Int((brightness * 100).rounded()))%"
        case .airConditioner:
            return "\(Int(targetTemperature.rounded()))°"
        }
    }
}

struct SmartHomeDevice: Identifiable, Equatable, Sendable {
    /// Unique across every provider (`hue:12`, `ha:light.kitchen`, `demo:living.main`).
    let id: String
    /// The lamp or AC id on the plan, so a scene can address this device.
    let planID: String
    var name: String
    var roomID: String
    var kind: SmartHomeDeviceKind
    var capabilities: [SmartHomeCapability]
    var state: SmartHomeDeviceState
    var provider: SmartHomeProviderID
    /// Where the plan draws it. Nil for a device the provider reports but the plan does not place.
    var position: SmartHomePoint?

    var supportsBrightness: Bool { capabilities.contains(.brightness) }
    var supportsColor: Bool { capabilities.contains(.color) }
    var supportsTemperature: Bool { capabilities.contains(.temperature) }

    func with(state: SmartHomeDeviceState) -> SmartHomeDevice {
        var copy = self
        copy.state = state
        return copy
    }
}

/// One instruction a provider can carry out. Small on purpose: a provider maps a handful of cases onto
/// its own API instead of growing a mirror of every vendor's vocabulary.
enum SmartHomeCommand: Equatable, Sendable {
    case setPower(deviceID: String, on: Bool)
    case setBrightness(deviceID: String, value: Double)
    case setColor(deviceID: String, hex: String)
    case setTargetTemperature(deviceID: String, celsius: Double)
}

/// Expands a scene into commands, purely. The `"*"` entry is applied to every device of its kind and a
/// specific id laid over it wins, so "all off, the TV strip on" needs no special case.
enum SmartHomeScenePlanner {
    static func plans(for scene: SmartHomeSceneSpec, devices: [SmartHomeDevice]) -> [SmartHomeDevice] {
        devices.map { device in
            var state = device.state
            switch device.kind {
            case .light:
                let change = scene.lights[device.planID] ?? scene.lights["*"]
                guard let change else { return device }
                if let on = change.on { state.isOn = on }
                if let brightness = change.brightness, device.supportsBrightness {
                    state.brightness = min(max(brightness, 0), 1)
                }
                if let color = change.color, device.supportsColor { state.colorHex = color }
            case .airConditioner:
                let change = scene.acs[device.planID] ?? scene.acs["*"]
                guard let change else { return device }
                if let on = change.on { state.isOn = on }
                if let target = change.target, device.supportsTemperature { state.targetTemperature = target }
            }
            return device.with(state: state)
        }
    }

    /// The commands that put the home into a scene, compared against the states we already hold so a
    /// device that is already where the scene wants it is left alone.
    static func commands(for scene: SmartHomeSceneSpec, devices: [SmartHomeDevice]) -> [SmartHomeCommand] {
        let planned = plans(for: scene, devices: devices)
        var commands: [SmartHomeCommand] = []
        for (current, target) in zip(devices, planned) {
            if current.state.isOn != target.state.isOn {
                commands.append(.setPower(deviceID: current.id, on: target.state.isOn))
            }
            // An off lamp needs no brightness or colour change: it would be a second write for nothing.
            guard target.state.isOn else { continue }
            if current.state.brightness != target.state.brightness, current.supportsBrightness {
                commands.append(.setBrightness(deviceID: current.id, value: target.state.brightness))
            }
            if let hex = target.state.colorHex, hex != current.state.colorHex, current.supportsColor {
                commands.append(.setColor(deviceID: current.id, hex: hex))
            }
            if current.state.targetTemperature != target.state.targetTemperature,
               current.supportsTemperature {
                commands.append(.setTargetTemperature(deviceID: current.id,
                                                      celsius: target.state.targetTemperature))
            }
        }
        return commands
    }
}

// MARK: - Plan → devices

extension SmartHomePlan {
    /// The demo devices for this plan. A real provider replaces these; the ids stay `demo:<plan id>` so
    /// nothing that points at a lamp has to change when hardware is paired.
    var demoDevices: [SmartHomeDevice] {
        let lights = self.lights.map { light -> SmartHomeDevice in
            var capabilities: [SmartHomeCapability] = []
            let declared = light.capabilitiesSet
            if declared.contains("brightness") { capabilities.append(.brightness) }
            if declared.contains("color") { capabilities.append(.color) }
            if declared.contains("temp") { capabilities.append(.temperature) }
            return SmartHomeDevice(
                id: "demo:" + light.id, planID: light.id, name: light.name, roomID: light.room,
                kind: .light, capabilities: capabilities,
                state: SmartHomeDeviceState(isOn: false, brightness: 1, colorHex: light.color,
                                            targetTemperature: 22, currentTemperature: nil),
                provider: .simulated, position: light.pos)
        }
        let airConditioners = acs.map { ac -> SmartHomeDevice in
            SmartHomeDevice(
                id: "demo:" + ac.id, planID: ac.id, name: ac.name, roomID: ac.room,
                kind: .airConditioner, capabilities: [.temperature],
                state: SmartHomeDeviceState(isOn: false, brightness: 1, colorHex: nil,
                                            targetTemperature: 22,
                                            currentTemperature: outdoorTemp - 3),
                provider: .simulated, position: ac.pos)
        }
        return lights + airConditioners
    }
}

// MARK: - Energy estimate (SH-8)

/// A rough energy ledger: watts are estimated from what a device is doing (rated wattage × brightness),
/// not measured. It is event-driven — it only accrues when the store is told the devices changed or a
/// view asks for a summary — so nothing polls while the home is hidden. Time between launches is never
/// counted, because `lastSample` is transient.
struct SmartHomeEnergyLedger: Codable, Equatable, Sendable {
    /// `yyyy-MM-dd` → plan id → watt-hours.
    private(set) var days: [String: [String: Double]] = [:]
    private var lastSample: Date?
    private var lastWatts: [String: Double] = [:]

    private enum CodingKeys: String, CodingKey { case days }

    static let airConditionerWatts = 900.0

    /// Rated draw by lamp type; an unknown type counts as a 8 W bulb.
    static func ratedWatts(lightType: String?) -> Double {
        switch lightType {
        case "ceiling": return 12
        case "floor": return 9
        case "strip": return 6
        case "desk": return 5
        default: return 8
        }
    }

    static func watts(for device: SmartHomeDevice, lightType: String?) -> Double {
        guard device.state.isOn else { return 0 }
        switch device.kind {
        case .light: return ratedWatts(lightType: lightType) * min(max(device.state.brightness, 0.1), 1)
        case .airConditioner: return airConditionerWatts
        }
    }

    static func dayKey(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// Accrues the interval since the last sample at the previous draw (split at midnights), then takes
    /// the devices' current draw as the new baseline.
    mutating func record(devices: [SmartHomeDevice], lightTypes: [String: String],
                         now: Date, calendar: Calendar = .current) {
        if let start = lastSample, now > start {
            var cursor = start
            while cursor < now {
                let midnight = calendar.nextDate(after: cursor, matching: DateComponents(hour: 0),
                                                 matchingPolicy: .nextTime) ?? now
                let end = min(midnight, now)
                let hours = end.timeIntervalSince(cursor) / 3600
                let key = Self.dayKey(cursor, calendar: calendar)
                for (id, watts) in lastWatts where watts > 0 { days[key, default: [:]][id, default: 0] += watts * hours }
                cursor = end
            }
        }
        lastSample = now
        lastWatts = Dictionary(uniqueKeysWithValues: devices.map {
            ($0.planID, Self.watts(for: $0, lightType: lightTypes[$0.planID]))
        })
        if days.count > 30 { for key in days.keys.sorted().dropLast(30) { days[key] = nil } }
    }

    func wattHours(on day: Date, calendar: Calendar = .current) -> Double {
        (days[Self.dayKey(day, calendar: calendar)] ?? [:]).values.reduce(0, +)
    }

    /// Oldest first, ending today.
    func lastDays(_ count: Int, endingAt now: Date, calendar: Calendar = .current) -> [Double] {
        (0..<count).reversed().map { offset in
            wattHours(on: calendar.date(byAdding: .day, value: -offset, to: now) ?? now, calendar: calendar)
        }
    }

    /// The biggest consumers over the last `count` days, as (plan id, watt-hours).
    func topDevices(_ limit: Int, days count: Int = 7, endingAt now: Date,
                    calendar: Calendar = .current) -> [(id: String, wattHours: Double)] {
        var totals: [String: Double] = [:]
        for offset in 0..<count {
            let day = calendar.date(byAdding: .day, value: -offset, to: now) ?? now
            for (id, wh) in days[Self.dayKey(day, calendar: calendar)] ?? [:] { totals[id, default: 0] += wh }
        }
        return totals.sorted { $0.value > $1.value }.prefix(limit).map { (id: $0.key, wattHours: $0.value) }
    }
}
