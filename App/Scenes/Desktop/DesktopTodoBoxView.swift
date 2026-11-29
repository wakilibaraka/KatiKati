import AppKit
import SwiftUI

/// Desktop To-Do widget content. Shares the one `TasksController` (and `tasks.json`) with the edge-deck flyout.
struct DesktopTodoBoxView: View {
    @ObservedObject var tasks: TasksController
    let onAcquireLock: (DesktopInteractionLock) -> Void
    let onReleaseLock: (DesktopInteractionLock) -> Void

    @State private var draft = ""
    @FocusState private var fieldFocused: Bool

    private var visibleItems: [TaskItem] {
        tasks.list.items.sorted { lhs, rhs in
            if lhs.done != rhs.done { return !lhs.done }
            if lhs.important != rhs.important { return lhs.important }
            return false
        }
    }

    var body: some View {
        VStack(spacing: 6) {
            TextField(text: $draft, prompt: Text("Add a task…")) { EmptyView() }
                .textFieldStyle(.roundedBorder)
                .focused($fieldFocused)
                .onSubmit {
                    tasks.add(draft)
                    draft = ""
                }
                .onChange(of: fieldFocused) { _, focused in
                    if focused { onAcquireLock(.inlineRename) } else { onReleaseLock(.inlineRename) }
                }
                .padding(.horizontal, 8)
                .padding(.top, 6)

            if visibleItems.isEmpty {
                Spacer()
                Image(systemName: "checklist")
                    .font(.system(size: 22))
                    .foregroundStyle(.secondary)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(visibleItems) { task in row(task) }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 8)
                }
            }
        }
    }

    private func row(_ task: TaskItem) -> some View {
        HStack(spacing: 8) {
            Button { tasks.toggle(task.id) } label: {
                Image(systemName: task.done ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(task.done ? Color.accentColor : Color.secondary)
            }
            .buttonStyle(.plain)
            Text(verbatim: task.text)
                .font(.system(size: 12))
                .strikethrough(task.done)
                .foregroundStyle(task.done ? .secondary : .primary)
                .lineLimit(2)
            Spacer(minLength: 0)
            if task.important {
                Image(systemName: "star.fill").font(.system(size: 10)).foregroundStyle(.yellow)
            }
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .taskFolderAttachments(task, tasks: tasks)
        .contextMenu {
            TaskFolderPicker(item: task, tasks: tasks)
            Button { tasks.toggleImportant(task.id) } label: {
                Label(String(localized: "Important"), systemImage: task.important ? "star.slash" : "star")
            }
            Button(role: .destructive) { tasks.delete(task.id) } label: {
                Label(String(localized: "Delete"), systemImage: "trash")
            }
        }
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
