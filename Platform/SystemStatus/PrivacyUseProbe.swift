import AppKit
import CoreAudio
import CoreMediaIO

// Phase 36h — "is a camera / microphone in use right now?" Reads two CoreAudio / CoreMediaIO properties.
// It never opens a device, captures nothing, and needs no permission. The caller polls it only while the
// helper is on.

enum PrivacyUseProbe {
    /// Every device that can record. A recorder may pick a device that is not the system default (a
    /// Bluetooth headset next to the built-in mic), so asking only the default missed real sessions.
    static func inputDeviceIDs() -> [AudioObjectID] {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.filter { device in
            var streamsAddress = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamConfiguration,
                                                            mScope: kAudioObjectPropertyScopeInput,
                                                            mElement: kAudioObjectPropertyElementMain)
            var streamsSize: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(device, &streamsAddress, 0, nil, &streamsSize) == noErr, streamsSize > 0 else { return false }
            let buffer = UnsafeMutableRawPointer.allocate(byteCount: Int(streamsSize), alignment: MemoryLayout<AudioBufferList>.alignment)
            defer { buffer.deallocate() }
            guard AudioObjectGetPropertyData(device, &streamsAddress, 0, nil, &streamsSize, buffer) == noErr else { return false }
            let list = UnsafeMutableAudioBufferListPointer(buffer.assumingMemoryBound(to: AudioBufferList.self))
            return list.contains { $0.mNumberChannels > 0 }
        }
    }

    static func microphoneInUse() -> Bool {
        inputDeviceIDs().contains { device in
            var running: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            var runningAddress = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            return AudioObjectGetPropertyData(device, &runningAddress, 0, nil, &size, &running) == noErr && running != 0
        }
    }

    static func cameraInUse() -> Bool {
        var address = CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices), mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal), mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
        var size: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(CMIOObjectID(kCMIOObjectSystemObject), &address, 0, nil, &size) == noErr, size > 0 else { return false }
        var ids = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(CMIOObjectID(kCMIOObjectSystemObject), &address, 0, nil, size, &used, &ids) == noErr else { return false }
        return ids.contains { id in
            var running: UInt32 = 0
            var runningSize: UInt32 = 0
            var runningAddress = CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere), mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal), mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
            return CMIOObjectGetPropertyData(id, &runningAddress, 0, nil, UInt32(MemoryLayout<UInt32>.size), &runningSize, &running) == noErr && running != 0
        }
    }
}

/// Runtime trace for the privacy path, off unless `KATI_TRACE_PRIVACY` is set. It exists so the
/// listener path can be checked against a real microphone instead of being assumed to work.
enum PrivacyTrace {
    static let enabled = ProcessInfo.processInfo.environment["KATI_TRACE_PRIVACY"] != nil
    static func log(_ text: String) {
        guard enabled else { return }
        FileHandle.standardError.write(Data((text + "\n").utf8))
    }
}

/// Push instead of poll: the default input device changing, that device starting or stopping, and a
/// camera device starting or stopping are the only moments either probe can change. With no device
/// event the app holds no timer, so a paused Mac is not woken to re-read the same two flags.
@MainActor
final class PrivacyUseObserver {
    static let shared = PrivacyUseObserver()

    private var handler: (() -> Void)?
    private var deviceListeners: [(AudioObjectID, AudioObjectPropertyListenerBlock)] = []
    private var cmioListeners: [(CMIOObjectID, CMIOObjectPropertyListenerBlock)] = []
    private var hardwareListeners: [(AudioObjectPropertySelector, AudioObjectPropertyListenerBlock)] = []
    private var cmioHardwareListener: CMIOObjectPropertyListenerBlock?

    var isListening: Bool { handler != nil }

    func start(_ handler: @escaping () -> Void) {
        self.handler = handler
        guard hardwareListeners.isEmpty else { return }
        let queue = DispatchQueue.main
        // The device list changes (a headset arrives) and the default input changes (the user switches).
        for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultInputDevice] {
            var address = AudioObjectPropertyAddress(
                mSelector: selector,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain)
            let hardware: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                Task { @MainActor in self?.attachDevice() }
            }
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, queue, hardware)
            hardwareListeners.append((selector, hardware))
        }
        attachDevice()

        var devicesAddress = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
        let camera: CMIOObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor in self?.attachCameras() }
        }
        CMIOObjectAddPropertyListenerBlock(CMIOObjectID(kCMIOObjectSystemObject), &devicesAddress, queue, camera)
        cmioHardwareListener = camera
        attachCameras()
        handler()
    }

    /// The running flag belongs to each device, and devices come and go: follow every input device.
    private func attachDevice() {
        for (id, block) in deviceListeners {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain)
            AudioObjectRemovePropertyListenerBlock(id, &address, DispatchQueue.main, block)
        }
        deviceListeners = []
        for device in PrivacyUseProbe.inputDeviceIDs() {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain)
            let running: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                Task { @MainActor in self?.handler?() }
            }
            if AudioObjectAddPropertyListenerBlock(device, &address, DispatchQueue.main, running) == noErr {
                deviceListeners.append((device, running))
            }
        }
        handler?()
    }

    private func attachCameras() {
        for (id, block) in cmioListeners {
            var address = CMIOObjectPropertyAddress(
                mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere),
                mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
            CMIOObjectRemovePropertyListenerBlock(id, &address, DispatchQueue.main, block)
        }
        cmioListeners = []
        var listAddress = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
        var size: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(CMIOObjectID(kCMIOObjectSystemObject), &listAddress, 0, nil, &size) == noErr, size > 0 else { handler?(); return }
        var ids = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(CMIOObjectID(kCMIOObjectSystemObject), &listAddress, 0, nil, size, &used, &ids) == noErr else { handler?(); return }
        for id in ids {
            var address = CMIOObjectPropertyAddress(
                mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere),
                mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
            let block: CMIOObjectPropertyListenerBlock = { [weak self] _, _ in
                Task { @MainActor in self?.handler?() }
            }
            if CMIOObjectAddPropertyListenerBlock(id, &address, DispatchQueue.main, block) == noErr {
                cmioListeners.append((id, block))
            }
        }
        handler?()
    }

    func stop() {
        handler = nil
        for (id, block) in deviceListeners {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain)
            AudioObjectRemovePropertyListenerBlock(id, &address, DispatchQueue.main, block)
        }
        deviceListeners = []
        for (id, block) in cmioListeners {
            var address = CMIOObjectPropertyAddress(
                mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere),
                mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
            CMIOObjectRemovePropertyListenerBlock(id, &address, DispatchQueue.main, block)
        }
        cmioListeners = []
        for (selector, hardware) in hardwareListeners {
            var address = AudioObjectPropertyAddress(
                mSelector: selector,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain)
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, DispatchQueue.main, hardware)
        }
        hardwareListeners = []
        if let camera = cmioHardwareListener {
            var address = CMIOObjectPropertyAddress(
                mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
                mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
            CMIOObjectRemovePropertyListenerBlock(CMIOObjectID(kCMIOObjectSystemObject), &address, DispatchQueue.main, camera)
            cmioHardwareListener = nil
        }
    }
}

/// The two dots, click-through, parked beside the notch / under the top edge.
@MainActor
final class PrivacyDotController {
    private var panel: NSPanel?
    private var shown: PrivacyDots?

    func update(_ dots: PrivacyDots) {
        guard dots != shown else { return }
        shown = dots
        guard !dots.isEmpty else { panel?.orderOut(nil); return }
        let host = NSHostingView(rootView: PrivacyDotsView(dots: dots))
        let size = host.fittingSize
        host.setFrameSize(size)
        let panel = self.panel ?? {
            let p = NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false
            p.level = .statusBar; p.ignoresMouseEvents = true; p.hidesOnDeactivate = false
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            self.panel = p
            return p
        }()
        panel.contentView = host
        panel.setContentSize(size)
        if let screen = NSScreen.main {
            panel.setFrameOrigin(NSPoint(x: screen.frame.midX + 110, y: screen.frame.maxY - size.height - 4))
        }
        panel.orderFrontRegardless()
        PrivacyTrace.log("privacy dot shown camera=\(dots.camera) mic=\(dots.microphone) frame=\(panel.frame)")
    }

    func hide() { panel?.orderOut(nil); panel = nil; shown = nil }
}

import SwiftUI

struct PrivacyDotsView: View {
    let dots: PrivacyDots
    var body: some View {
        HStack(spacing: 4) {
            if dots.camera { Circle().fill(Color.green).frame(width: 8, height: 8).accessibilityLabel(Text("Camera in use")) }
            if dots.microphone { Circle().fill(Color.orange).frame(width: 8, height: 8).accessibilityLabel(Text("Microphone in use")) }
        }
        .padding(4)
    }
}
