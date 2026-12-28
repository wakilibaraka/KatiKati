import Foundation

/// Phase 59c — the battery numbers past its percentage: time to empty or full, the watts going in, the
/// thermal pressure macOS reports, and whether Low Power Mode is on. Every field is optional: a Mac
/// without a battery, a key this machine does not publish, and macOS's "still calculating" sentinel all
/// read as nil — never as a zero that looks like a real reading.
struct PowerFacts: Equatable, Sendable {
    /// Seconds to empty on battery, to full while charging; nil until macOS has an estimate.
    var secondsRemaining: Int?
    /// Watts flowing into the battery. Nil on battery or with nothing flowing.
    var watts: Double?
    var thermal: PowerThermal = .nominal
    var isLowPowerMode = false
    /// Whether `secondsRemaining` counts to empty (on battery) or to full (charging).
    var isCharging = false

    static let empty = PowerFacts()

    /// `Time to Empty` / `Time to Full Charge` are minutes. 65535 is macOS's "calculating" and -1 or 0
    /// mean "no estimate" — all three are nil, not "0 minutes".
    static func secondsRemaining(powerSource info: [String: Any], isCharging: Bool) -> Int? {
        guard let minutes = info[isCharging ? "Time to Full Charge" : "Time to Empty"] as? Int,
              minutes > 0, minutes != 65535 else { return nil }
        return minutes * 60
    }

    /// mA × mV = µW, so the product is divided by a million. A discharging amperage arrives as the
    /// unsigned 64-bit wrap; reading it through `Int64(bitPattern:)` is what makes it negative again,
    /// and nothing flowing into the battery is nil rather than a negative wattage.
    static func watts(amperage: Int64?, millivolts: Int64?) -> Double? {
        guard let amperage, let millivolts, millivolts > 0 else { return nil }
        let value = Double(amperage) * Double(millivolts) / 1_000_000
        return value > 0 ? value : nil
    }

    /// "1h 24m" / "48m"; nil when there is no estimate.
    static func durationText(_ seconds: Int?) -> String? {
        guard let seconds, seconds > 0 else { return nil }
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        if hours > 0 { return "\(hours)h \(minutes)m" }
        return "\(max(1, minutes))m"
    }

    /// One line for a tile or a tooltip: "1h 24m left · 18.2 W · Fair".
    var summary: String? {
        var parts: [String] = []
        if let remaining = Self.durationText(secondsRemaining) {
            parts.append(isCharging ? "\(remaining) \(String(localized: "to full"))"
                                    : "\(remaining) \(String(localized: "left"))")
        }
        if let watts { parts.append(String(format: "%.1f W", watts)) }
        if thermal != .nominal { parts.append(thermal.name) }
        if isLowPowerMode { parts.append(String(localized: "Low Power Mode")) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// `ProcessInfo.ThermalState`, named. A machine that is merely warm reads `nominal`, so the UI only
/// mentions heat when the OS says there is some.
enum PowerThermal: String, CaseIterable, Sendable {
    case nominal, fair, serious, critical

    init(_ state: ProcessInfo.ThermalState) {
        switch state {
        case .fair: self = .fair
        case .serious: self = .serious
        case .critical: self = .critical
        default: self = .nominal
        }
    }

    var name: String {
        switch self {
        case .nominal: return String(localized: "Nominal")
        case .fair: return String(localized: "Fair")
        case .serious: return String(localized: "Serious")
        case .critical: return String(localized: "Critical")
        }
    }
}

// MARK: - ST-5: Battery details, power flow and energy impact

/// Public, read-only battery facts. Every field is optional: a missing registry key stays nil.
struct BatteryDetails: Equatable, Sendable {
    var cycleCount: Int?
    var healthPercent: Int?
    var voltage: Double?
    var amperage: Double?
    var adapterWatts: Double?
    var systemWatts: Double?
    var batteryWatts: Double?
    var chargeLimit: Int?
    var isCharging: Bool
    var isLowPowerMode: Bool

    init(registry: [String: Any]? = nil, powerSource: [String: Any]? = nil, facts: PowerFacts = .empty) {
        let registry = registry ?? [:]
        func number(_ value: Any?) -> Double? {
            if let n = value as? NSNumber { return n.doubleValue }
            if let i = value as? Int { return Double(i) }
            if let d = value as? Double { return d }
            return nil
        }
        func signed(_ value: Any?) -> Double? {
            guard let n = value as? NSNumber else { return number(value) }
            let raw = n.uint64Value
            return raw > UInt64(Int64.max) ? Double(Int64(bitPattern: raw)) : n.doubleValue
        }
        let health = BatteryHealth(registry: registry)
        cycleCount = (registry["CycleCount"] as? NSNumber)?.intValue ?? health?.cycleCount
        healthPercent = health?.healthPercent
        let millivolts = number(registry["Voltage"])
        voltage = millivolts.map { $0 / 1000 }
        let milliamp = signed(registry["InstantAmperage"])
        amperage = milliamp.map { $0 / 1000 }
        if let millivolts, let milliamp, millivolts > 0 {
            batteryWatts = abs(Double(milliamp) * Double(millivolts) / 1_000_000)
        }
        let adapter = registry["AdapterDetails"] as? [String: Any]
        adapterWatts = number(adapter?["Watts"])
        let telemetry = registry["PowerTelemetryData"] as? [String: Any]
        if let milliwatts = number(telemetry?["SystemPowerIn"]) {
            systemWatts = milliwatts > 0 ? milliwatts / 1000 : nil
        }
        let limit = number(powerSource?["Charge Limit"])
        chargeLimit = limit.map { Int($0.rounded()) }
        isCharging = facts.isCharging
        isLowPowerMode = facts.isLowPowerMode
    }

    var formattedVoltage: String { voltage.map { String(format: "%.2f V", $0) } ?? "–" }
    var formattedCurrent: String { amperage.map { String(format: "%.2f A", $0) } ?? "–" }
    var formattedCycles: String { cycleCount.map(String.init) ?? "–" }
    var formattedHealth: String { healthPercent.map { "\($0)%" } ?? "–" }
}

struct PowerFlow: Equatable, Sendable {
    var inputWatts: Double?
    var batteryWatts: Double?
    var systemWatts: Double?

    /// Only measured branches are returned. A missing input never invents a battery or system value.
    static func make(inputWatts: Double?, batteryWatts: Double?, isCharging: Bool, systemInputWatts: Double?) -> PowerFlow {
        let input = inputWatts ?? systemInputWatts
        let battery = isCharging ? batteryWatts : nil
        let system: Double?
        if let input, let battery {
            system = max(0, input - battery)
        } else if let input, !isCharging {
            system = input
        } else {
            system = systemInputWatts
        }
        return PowerFlow(inputWatts: input, batteryWatts: battery, systemWatts: system)
    }

    init(inputWatts: Double? = nil, batteryWatts: Double? = nil, systemWatts: Double? = nil) {
        self.inputWatts = inputWatts
        self.batteryWatts = batteryWatts
        self.systemWatts = systemWatts
    }

    init(details: BatteryDetails, isCharging: Bool, adapterWatts: Double? = nil) {
        self = .make(inputWatts: adapterWatts ?? details.adapterWatts, batteryWatts: details.batteryWatts,
                     isCharging: isCharging, systemInputWatts: details.systemWatts)
    }

    var hasMeasuredBranch: Bool { inputWatts != nil || batteryWatts != nil || systemWatts != nil }

    static func wattsText(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "–" }
        return String(format: "%.1f W", value)
    }
}

struct EnergyImpactRow: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let cpuActivity: Double
    let energyJoules: Double?

    var displayValue: String {
        if let energyJoules, energyJoules.isFinite {
            return String(format: "%.1f J", energyJoules)
        }
        return "\(Int(cpuActivity.rounded()))% CPU"
    }

    var isEnergyEstimate: Bool { energyJoules != nil }
}

struct EnergyImpactSample: Equatable, Sendable {
    let timestamp: TimeInterval
    let pid: Int32
    let name: String
    let cpuActivity: Double
    let energyJoules: Double?
}

enum EnergyImpactModel {
    /// Rolling average over a bounded window. Samples older than the window are ignored; rows sort
    /// by measured energy first, then by CPU activity; the list is capped to `limit`.
    static func ranked(samples: [EnergyImpactSample], now: TimeInterval, window: TimeInterval = 60, limit: Int = 10) -> [EnergyImpactRow] {
        guard limit > 0, window > 0 else { return [] }
        let recent = samples.filter { $0.timestamp <= now && now - $0.timestamp <= window }
        let grouped = Dictionary(grouping: recent, by: \.pid)
        let rows: [EnergyImpactRow] = grouped.values.compactMap { group in
            guard let first = group.first else { return nil }
            let cpu = group.map(\.cpuActivity).reduce(0, +) / Double(group.count)
            let energies = group.compactMap(\.energyJoules)
            let energy = energies.isEmpty ? nil : energies.reduce(0, +)
            return EnergyImpactRow(id: "\(first.pid)", name: first.name, cpuActivity: cpu, energyJoules: energy)
        }
        return Array(rows.sorted {
            if ($0.energyJoules != nil) != ($1.energyJoules != nil) { return $0.energyJoules != nil }
            if let l = $0.energyJoules, let r = $1.energyJoules, l != r { return l > r }
            if $0.cpuActivity != $1.cpuActivity { return $0.cpuActivity > $1.cpuActivity }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }.prefix(limit))
    }
}
