import SwiftUI

// HC-5 — the plan editor.
//
// Rearranging a home is dragging a pin, not typing coordinates: the plan is drawn under the pointer and
// a drag moves the selected lamp or AC across the floor, because the canvas's inverse projection turns
// a screen delta into metres. Rooms, lamps and ACs can be added, renamed and removed, and the whole
// document can be written out or read back in.
//
// Edits are made on a copy and saved once, so cancelling the sheet leaves the home exactly as it was.

struct SmartHomePlanEditor: View {
    @ObservedObject var store: SmartHomeStore
    let onClose: () -> Void

    @State private var draft: SmartHomePlan
    @State private var selectedDeviceID: String?
    @State private var levelID: String?
    @State private var lastTranslation: CGSize = .zero

    @State private var azimuth: Double
    @State private var elevation: Double
    @State private var zoom: CGFloat = 1
    @State private var pan: CGSize = .zero

    init(store: SmartHomeStore, onClose: @escaping () -> Void) {
        self.store = store
        self.onClose = onClose
        _draft = State(initialValue: store.plan)
        _levelID = State(initialValue: store.plan.levels.first?.id)
        _azimuth = State(initialValue: store.plan.camera.azimuth)
        _elevation = State(initialValue: store.plan.camera.elevation)
    }

    /// The draft's devices, so the canvas can glow a lamp that was just moved.
    private var draftDevices: [SmartHomeDevice] { visiblePlan.demoDevices }

    /// The level being edited; a single-storey draft is shown whole.
    private var visiblePlan: SmartHomePlan { draft.slice(level: levelID) }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            levelBar
            HStack(spacing: 0) {
                canvas
                Divider()
                inspector.frame(width: 260)
            }
        }
        .frame(width: 880, height: 560)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "square.and.pencil").foregroundStyle(.secondary)
            Text(String(localized: "Edit Layout")).font(.headline)
            Spacer()
            Button(String(localized: "Cancel")) { onClose() }
            Button(String(localized: "Done")) { save() }
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("SmartHomeEditorDone")
        }
        .padding(14)
    }

    private var canvas: some View {
        GeometryReader { proxy in
            let projection = SmartHomeFloorPlanLayout.projection(
                for: visiblePlan, size: proxy.size, azimuth: azimuth, elevation: elevation,
                zoom: zoom, pan: pan)
            ZStack {
                FloorPlanCanvas(plan: visiblePlan, devices: draftDevices,
                                azimuth: $azimuth, elevation: $elevation, zoom: $zoom, pan: $pan,
                                showsRoomLabels: true, interactive: false,
                                selectedDeviceID: selectedDeviceID)
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(moveGesture(projection: projection))
                    .simultaneousGesture(SpatialTapGesture().onEnded { value in
                        selectDevice(at: value.location, projection: projection)
                    })
            }
            .background(Color.primary.opacity(0.03))
        }
    }

    /// Drags the selected lamp or AC across the floor. Incremental, so a long drag cannot drift.
    private func moveGesture(projection: SmartHomeProjection) -> some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                guard let selectedDeviceID else { return }
                let delta = CGSize(width: value.translation.width - lastTranslation.width,
                                   height: value.translation.height - lastTranslation.height)
                lastTranslation = value.translation
                guard let offset = projection.planOffset(forScreenDelta: delta) else { return }
                if let index = draft.lights.firstIndex(where: { $0.id == planID(of: selectedDeviceID) }) {
                    draft.lights[index].pos = SmartHomePoint(draft.lights[index].pos.x + offset.x,
                                                             draft.lights[index].pos.z + offset.z)
                } else if let index = draft.acs.firstIndex(where: { $0.id == planID(of: selectedDeviceID) }) {
                    draft.acs[index].pos = SmartHomePoint(draft.acs[index].pos.x + offset.x,
                                                          draft.acs[index].pos.z + offset.z)
                }
            }
            .onEnded { _ in lastTranslation = .zero }
    }

    private func selectDevice(at location: CGPoint, projection: SmartHomeProjection) {
        var nearest: (id: String, distance: CGFloat)?
        for device in draftDevices {
            guard let position = device.position else { continue }
            let point = projection.point(position)
            let distance = hypot(point.x - location.x, point.y - location.y)
            if distance < 18, nearest == nil || distance < nearest!.distance {
                nearest = (device.id, distance)
            }
        }
        selectedDeviceID = nearest?.id
    }

    private var inspector: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(String(localized: "Rooms"))
                    .font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                ForEach($draft.rooms) { $room in
                    if draft.levels.isEmpty || draft.levelID(of: room) == levelID {
                    HStack(spacing: 6) {
                        TextField("Room name", text: $room.name)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11))
                        Button {
                            removeRoom(room.id)
                        } label: {
                            Image(systemName: "minus.circle").font(.system(size: 11))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                    }
                    }
                }
                Button(String(localized: "Add Room")) { addRoom() }
                    .font(.system(size: 11))

                Divider()

                Text(String(localized: "Devices"))
                    .font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                ForEach(visiblePlan.lights) { light in
                    deviceEditorRow(id: light.id, name: light.name, symbol: "lightbulb",
                                    isSelected: selectedDeviceID == "demo:" + light.id)
                }
                ForEach(visiblePlan.acs) { ac in
                    deviceEditorRow(id: ac.id, name: ac.name, symbol: "wind",
                                    isSelected: selectedDeviceID == "demo:" + ac.id)
                }

                HStack(spacing: 8) {
                    Button(String(localized: "Add Light")) { addLight() }
                    Button(String(localized: "Add AC")) { addAC() }
                }
                .font(.system(size: 11))

                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func deviceEditorRow(id: String, name: String, symbol: String, isSelected: Bool) -> some View {
        Button {
            selectedDeviceID = isSelected ? nil : "demo:" + id
        } label: {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 10))
                Text(verbatim: name).font(.system(size: 11)).lineLimit(1)
                Spacer(minLength: 0)
                if isSelected { Image(systemName: "scope").font(.system(size: 10)) }
            }
            .contentShape(Rectangle())
            .padding(.vertical, 2)
            .foregroundStyle(isSelected ? Color.accentColor : .primary)
        }
        .buttonStyle(.plain)
    }

    private func planID(of deviceID: String) -> String {
        deviceID.hasPrefix("demo:") ? String(deviceID.dropFirst(5)) : deviceID
    }

    // MARK: - Editing

    private func addRoom() {
        let id = SmartHomePlan.nextID(prefix: "room", existing: draft.rooms.map(\.id))
        draft.rooms.append(SmartHomeRoom(
            id: id, name: String(localized: "New Room"),
            rect: [0, 0, 3, 3], floor: "oak", level: levelID))
    }

    private var levelBar: some View {
        HStack(spacing: 8) {
            Text(String(localized: "Levels"))
                .font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
            ForEach($draft.levels) { $level in
                if level.id == levelID {
                    TextField(String(localized: "Level Name"), text: $level.name)
                        .textFieldStyle(.roundedBorder).font(.system(size: 11)).frame(width: 120)
                } else {
                    Button(level.name) { levelID = level.id; selectedDeviceID = nil }
                        .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            Button(String(localized: "Add Level")) {
                levelID = draft.addLevel()
                selectedDeviceID = nil
            }
            .font(.system(size: 11))
            if let levelID {
                Button(String(localized: "Remove Level")) {
                    draft.removeLevel(levelID)
                    self.levelID = draft.levels.first?.id
                    selectedDeviceID = nil
                }
                .font(.system(size: 11))
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
    }

    private func removeRoom(_ id: String) {
        draft.rooms.removeAll { $0.id == id }
        draft.lights.removeAll { $0.room == id }
        draft.acs.removeAll { $0.room == id }
    }

    private func addLight() {
        let room = visiblePlan.rooms.first
        let id = SmartHomePlan.nextID(prefix: "light", existing: draft.lights.map(\.id))
        draft.lights.append(SmartHomeLightSpec(
            id: id, name: String(localized: "New Light"),
            room: room?.id ?? "", type: "ceiling",
            pos: room?.center ?? SmartHomePoint(1, 1), y: nil, rot: nil, length: nil,
            capabilities: ["brightness"], color: nil))
    }

    private func addAC() {
        let room = visiblePlan.rooms.first
        let id = SmartHomePlan.nextID(prefix: "ac", existing: draft.acs.map(\.id))
        draft.acs.append(SmartHomeACSpec(
            id: id, name: String(localized: "New AC"), room: room?.id ?? "",
            wall: "west", pos: room?.center ?? SmartHomePoint(1, 1), y: 2.2))
    }

    // MARK: - Saving

    /// One write, on Done: the draft is discarded if the sheet is cancelled.
    private func save() {
        var plan = draft
        plan.camera = SmartHomeCamera(azimuth: azimuth, elevation: elevation)
        store.replacePlan(plan)
        onClose()
    }
}
