import SwiftUI

/// To-dos with a per-task time tracker (Phase 7A-P3). Reuses the band-tile look of Reminders / Alarms.
struct TasksFlyoutView: View {
    @ObservedObject private var tasks = ProductivityServices.shared.tasks
    @AppStorage(TilePalette.storageKey) private var palette: TilePalette = .classic
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.edgeBarStyle) private var barStyle
    @State private var draft = ""

    var body: some View {
        let size = ProductivityFlyout.size(.tasks)
        let env = TileEnv(palette: palette, isDark: colorScheme == .dark, glass: barStyle == .liquidGlass)
        let list = tasks.list
        BandTile(env: env, kind: .reminders, width: size.width - 16, height: size.height - 16, header: {
            HStack {
                Text("Tasks")
                Spacer()
                if list.items.contains(where: { $0.done }) {
                    Button { tasks.clearCompleted() } label: { Image(systemName: "trash") }
                        .buttonStyle(.plain).help(Text("Clear Completed"))
                }
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    // Ticks only while a tracker is running (the view is static otherwise).
                    Text(verbatim: TaskDisplay.duration(list.totalTracked(at: list.runningID == nil ? Date(timeIntervalSince1970: 0) : ctx.date)))
                        .monospacedDigit().opacity(list.runningID == nil ? 0 : 0.85)
                }
            }
        }, content: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    TextField("Add a task", text: $draft, onCommit: addDraft).textFieldStyle(.roundedBorder)
                    Button(action: addDraft) { Image(systemName: "plus.circle.fill").font(.system(size: 16)) }
                        .buttonStyle(.plain).foregroundColor(env.accent(.reminders)).help(Text("Add a task"))
                        .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                if list.items.isEmpty {
                    Text("No tasks").font(.system(size: 12, weight: .semibold)).foregroundColor(env.secondary).padding(.top, 4)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(list.items.smartOrdered) { item in row(item, env: env) }
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        })
        .padding(8)
    }

    private func addDraft() { tasks.add(draft); draft = "" }

    private func row(_ item: TaskItem, env: TileEnv) -> some View {
        HStack(spacing: 6) {
            Button { tasks.toggle(item.id) } label: {
                Image(systemName: item.done ? "checkmark.circle.fill" : "circle").font(.system(size: 14))
            }
            .buttonStyle(.plain).foregroundColor(env.accent(.reminders))
            Text(item.text)
                .font(.system(size: 12, weight: item.important ? .bold : .semibold))
                .strikethrough(item.done).opacity(item.done ? 0.45 : 1).lineLimit(1)
            Spacer(minLength: 4)
            if let due = item.due, !item.done { dueBadge(due, env: env) }
            if !item.done {
                Button { tasks.toggleTracking(item.id) } label: {
                    HStack(spacing: 3) {
                        if item.runningSince != nil {
                            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                                Text(verbatim: TaskDisplay.duration(item.elapsed(at: ctx.date))).monospacedDigit()
                            }
                        } else if item.trackedSeconds > 0 {
                            Text(verbatim: TaskDisplay.duration(item.trackedSeconds)).monospacedDigit().opacity(0.6)
                        }
                        Image(systemName: item.runningSince != nil ? "pause.circle.fill" : "play.circle")
                    }
                    .font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(.plain).foregroundColor(item.runningSince != nil ? env.accent(.reminders) : env.secondary)
            }
        }
        .frame(height: 28)
        .taskFolderAttachments(item, tasks: tasks)
        .contextMenu {
            TaskFolderPicker(item: item, tasks: tasks)
            if item.important { Button("Unmark Important") { tasks.toggleImportant(item.id) } }
            else { Button("Mark Important") { tasks.toggleImportant(item.id) } }
            if !item.done {
                Button("Due Today") { tasks.setDue(item.id, Date()) }
                Button("Due Tomorrow") { tasks.setDue(item.id, Calendar.current.date(byAdding: .day, value: 1, to: Date())) }
                if item.due != nil { Button("Clear Due Date") { tasks.setDue(item.id, nil) } }
            }
            Button("Delete") { tasks.delete(item.id) }
        }
    }

    @ViewBuilder private func dueBadge(_ due: Date, env: TileEnv) -> some View {
        let state = TaskDue(due)
        Group {
            switch state {
            case .overdue: Text("Overdue")
            case .today: Text("Today")
            case .tomorrow: Text("Tomorrow")
            case .later: Text(verbatim: due.formatted(.dateTime.month(.abbreviated).day()))
            }
        }
        .font(.system(size: 10, weight: .semibold)).foregroundColor(state == .overdue ? .red : env.secondary)
    }
}

struct TaskFolderPicker: View {
    let item: TaskItem
    let tasks: TasksController

    var body: some View {
        Button("Attach Folder…") {
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.allowsMultipleSelection = true
            panel.begin { response in
                if response == .OK { tasks.attachFolders(panel.urls, to: item.id) }
            }
        }
    }
}

extension View {
    func taskFolderAttachments(_ item: TaskItem, tasks: TasksController) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            self
            ForEach(item.folderPaths, id: \.self) { path in
                let url = URL(fileURLWithPath: path, isDirectory: true)
                let name = FileManager.default.displayName(atPath: path)
                Button {
                    if !NSWorkspace.shared.open(url) { NSSound.beep() }
                } label: {
                    Label(name, systemImage: "folder").lineLimit(1)
                }
                .buttonStyle(.plain)
                .font(.caption)
                .onDrag { FileDragItemProvider.make(for: url) }
                .contextMenu {
                    Button("Detach Folder") { tasks.detachFolder(path, from: item.id) }
                }
            }
        }
        .contentShape(Rectangle())
        .dropDestination(for: URL.self) { urls, _ in tasks.attachFolders(urls, to: item.id) }
    }
}
