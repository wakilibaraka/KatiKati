import AppKit
import SwiftUI

/// Phase 11.2 — the notch Storage page.
///
/// One capacity strip for the startup volume, the other mounted local volumes, and the shared scan's
/// status and results. Opening the page reads volume metadata only: no directory walk starts until the
/// owner presses Scan, and the page never starts its own timer. Detailed cleanup stays in the Side Deck,
/// which this page opens with **Review in Side Deck**.
struct NotchStoragePage: View {
    @ObservedObject private var scanner = StorageScanService.shared
    @State private var owner = UUID()
    @State private var snapshot = StoragePageSnapshot(startup: nil, others: [])

    private var summary: StorageScanSummary {
        StorageScanSummary(
            phase: scanner.state == .scanning ? .scanning : scanner.state == .done ? .done : .idle,
            wasCancelled: scanner.lastRunCancelled,
            fileCount: scanner.files.count,
            developerCount: scanner.dev.count,
            accessLimited: !scanner.hasFullDiskAccess
        )
    }

    /// Compact card inset: the 190 pt presets give a page about 132 pt of height, so the wide layout
    /// has to be denser than the roomier 236 pt FunNotch panel.
    private let cardPadding: CGFloat = 9

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 8) {
                VStack(spacing: 6) {
                    capacityStrip
                    volumesCard
                }
                .frame(width: 220)
                scanCard(showActions: true).frame(minWidth: 300, maxWidth: .infinity)
            }
            VStack(spacing: 5) {
                scanActions.padding(.horizontal, cardPadding)
                ScrollView(.vertical) {
                    VStack(spacing: 8) {
                        capacityStrip
                        volumesCard
                        scanCard(showActions: false)
                    }
                }
            }
        }
        .task {
            refreshVolumes()
            // A capture lever, never a normal path: the page still starts no scan merely by appearing.
            if DebugSwitch.storageScanDemo.isEnabled() {
                do {
                    try await Task.sleep(for: .seconds(1))
                    guard !Task.isCancelled else { return }
                    scanner.scan(owner: owner)
                } catch {
                    return
                }
            }
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { _ in
            refreshVolumes()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) { _ in
            refreshVolumes()
        }
        // Cancels only this page's run: a scan the Side Deck started keeps going.
        .onDisappear { scanner.cancel(owner: owner) }
    }

    private func refreshVolumes() {
        snapshot = StoragePageSnapshot(volumes: DriveInventory.volumes())
    }

    // MARK: - Capacity

    private var capacityStrip: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: "internaldrive")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.75))
                Text(verbatim: snapshot.startup?.name ?? String(localized: "Startup Disk"))
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let fraction = snapshot.startup?.usedFraction {
                    Text(verbatim: percent(fraction))
                        .font(.system(size: 9.5, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.6))
                }
            }

            if let capacity = snapshot.startup, let fraction = capacity.usedFraction {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule(style: .continuous).fill(Color.white.opacity(0.14))
                        Capsule(style: .continuous)
                            .fill(tint(for: fraction))
                            .frame(width: max(4, geo.size.width * CGFloat(fraction)))
                    }
                }
                .frame(height: 6)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("Used"))
                .accessibilityValue(Text(verbatim: percent(fraction)))

                HStack(alignment: .top, spacing: 10) {
                    value(Text("Used"), capacity.usedBytes)
                    value(Text("Available"), capacity.availableBytes)
                    Spacer(minLength: 0)
                }
            } else {
                Text("Unavailable")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
            }
        }
        .padding(cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .notchCard()
    }

    private func value(_ label: Text, _ bytes: Int64) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            label
                .font(.system(size: 9))
                .foregroundStyle(.white.opacity(0.5))
            Text(verbatim: Self.bytesText(bytes))
                .font(.system(size: 10.5, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: - Mounted volumes

    private var volumesCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text("Mounted Volumes")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.7))
                Spacer(minLength: 4)
                if !snapshot.others.isEmpty {
                    Text(verbatim: "\(snapshot.others.count)")
                        .font(.system(size: 9, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.45))
                }
            }
            if snapshot.others.isEmpty {
                Text("No Other Volumes")
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.5))
            } else {
                ForEach(snapshot.others.prefix(2)) { volume in
                    volumeRow(volume)
                }
                if snapshot.others.count > 2 {
                    Text(verbatim: "+\(snapshot.others.count - 2)")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.45))
                }
            }
        }
        .padding(cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .notchCard()
    }

    private func volumeRow(_ volume: StorageVolumeCapacity) -> some View {
        HStack(spacing: 6) {
            Image(systemName: volume.isRemovable ? "externaldrive" : "internaldrive")
                .font(.system(size: 9.5))
                .foregroundStyle(.white.opacity(0.6))
                .frame(width: 14)
            Text(verbatim: volume.name)
                .font(.system(size: 10.5, design: .rounded))
                .foregroundStyle(.white)
                .lineLimit(1)
            Spacer(minLength: 4)
            if let fraction = volume.usedFraction {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.14))
                        Capsule().fill(tint(for: fraction)).frame(width: max(2, geo.size.width * CGFloat(fraction)))
                    }
                }
                .frame(width: 30, height: 4)
                .accessibilityHidden(true)
            }
            Text(verbatim: volume.isAvailable ? Self.bytesText(volume.availableBytes) : String(localized: "Unavailable"))
                .font(.system(size: 9.5, weight: .medium, design: .rounded).monospacedDigit())
                .foregroundStyle(.white.opacity(0.6))
                .lineLimit(1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: volume.name))
        .accessibilityValue(Text(verbatim: volume.isAvailable
                                 ? String(localized: "Available") + " " + Self.bytesText(volume.availableBytes)
                                 : String(localized: "Unavailable")))
    }

    // MARK: - Scan

    private var scanActions: some View {
        HStack(spacing: 6) {
            scanControl
            statusLine
            Spacer(minLength: 4)
            Button {
                AppDelegate.shared?.showSideDeck(.storage)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.up.right.square")
                        .font(.system(size: 9, weight: .semibold))
                    Text("Review in Side Deck")
                        .font(.system(size: 9.5, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Capsule().fill(Color.white.opacity(0.12)))
            }
            .buttonStyle(.plain)
            .help(Text("Review in Side Deck"))
        }
    }

    private func scanCard(showActions: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if showActions { scanActions }

            if summary.accessLimited {
                Button {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
                        NSWorkspace.shared.open(url)
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "lock.open").font(.system(size: 9))
                        Text("Allow Full Disk Access")
                            .font(.system(size: 9.5, weight: .medium))
                    }
                    .foregroundStyle(.orange)
                }
                .buttonStyle(.plain)
                .help(Text("Allow Full Disk Access for the Whole Disk"))
            }

            ViewThatFits(in: .vertical) {
                results
                ScrollView(.vertical, showsIndicators: false) { results }
            }
        }
        .padding(cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .notchCard()
    }

    @ViewBuilder
    private var scanControl: some View {
        if scanner.state == .scanning {
            if scanner.isOwner(owner) {
                Button {
                    scanner.cancel(owner: owner)
                } label: {
                    scanLabel(Text("Cancel"), symbol: "stop.fill")
                }
                .buttonStyle(.plain)
            } else {
                ProgressView().controlSize(.mini).scaleEffect(0.7)
            }
        } else {
            Button {
                scanner.scan(owner: owner)
            } label: {
                scanLabel(Text("Scan"), symbol: "magnifyingglass")
            }
            .buttonStyle(.plain)
            .help(Text("Scan"))
        }
    }

    private func scanLabel(_ title: Text, symbol: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 9, weight: .semibold))
            title.font(.system(size: 9.5, weight: .semibold))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Capsule().fill(Color.white.opacity(0.14)))
    }

    private var statusLine: some View {
        Group {
            switch summary.phase {
            case .scanning:
                Text("Scanning…")
            case .done:
                if summary.isPartial {
                    Text("Partial Results")
                } else {
                    Text("Scan Complete")
                }
            case .idle:
                if summary.isPartial {
                    Text("Partial Results")
                } else if scanner.lastRunCancelled {
                    Text("Scan Cancelled")
                }
            }
        }
        .font(.system(size: 9.5, weight: .medium))
        .foregroundStyle(.white.opacity(0.55))
        .lineLimit(1)
        .accessibilityLabel(Text("Status"))
    }

    private var results: some View {
        HStack(alignment: .top, spacing: 10) {
            resultColumn(Text("Largest Files"), symbol: "doc", items: scanner.files)
            resultColumn(Text("Developer"), symbol: "hammer", items: scanner.dev)
        }
    }

    private func resultColumn(_ title: Text, symbol: String, items: [StorageItem]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 9))
                    .foregroundStyle(.white.opacity(0.55))
                title
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.7))
            }
            if items.isEmpty {
                Text(scanner.state == .scanning ? "Scanning…" : "Nothing Large Found")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.white.opacity(0.45))
            }
            ForEach(items.prefix(2)) { item in
                HStack(spacing: 5) {
                    Text(verbatim: item.name)
                        .font(.system(size: 10, design: .rounded))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(verbatim: Self.bytesText(item.bytes))
                        .font(.system(size: 9.5, weight: .medium, design: .rounded).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                }
                .help(Text(verbatim: item.path))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Formatting

    private func percent(_ fraction: Double) -> String {
        "\(Int((min(1, max(0, fraction)) * 100).rounded()))%"
    }

    private func tint(for fraction: Double) -> Color {
        if fraction >= 0.9 { return .red }
        if fraction >= 0.75 { return .orange }
        return .mint
    }

    /// Same formatter and count style the resting Disk Space chip prints.
    private static func bytesText(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, bytes), countStyle: .file)
    }
}
