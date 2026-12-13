import AppKit
import CoreAudio
import CoreMediaIO

// Phase 36h — "is a camera / microphone in use right now?" Reads two CoreAudio / CoreMediaIO properties.
// It never opens a device, captures nothing, and needs no permission. The caller polls it only while the
// helper is on.

enum PrivacyUseProbe {
    static func microphoneInUse() -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr, device != kAudioObjectUnknown else { return false }
        var running: UInt32 = 0
        size = UInt32(MemoryLayout<UInt32>.size)
        var runningAddress = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        return AudioObjectGetPropertyData(device, &runningAddress, 0, nil, &size, &running) == noErr && running != 0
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

/// Push instead of poll: the default input device changing, that device starting or stopping, and a
/// camera device starting or stopping are the only moments either probe can change. With no device
/// event the app holds no timer, so a paused Mac is not woken to re-read the same two flags.
@MainActor
final class PrivacyUseObserver {
    static let shared = PrivacyUseObserver()

    private var handler: (() -> Void)?
    private var deviceListeners: [(AudioObjectID, AudioObjectPropertyListenerBlock)] = []
    private var cmioListeners: [(CMIOObjectID, CMIOObjectPropertyListenerBlock)] = []
    private var hardwareListener: AudioObjectPropertyListenerBlock?
    private var cmioHardwareListener: CMIOObjectPropertyListenerBlock?

    var isListening: Bool { handler != nil }

    func start(_ handler: @escaping () -> Void) {
        self.handler = handler
        guard hardwareListener == nil else { return }
        let queue = DispatchQueue.main
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        let hardware: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor in self?.attachDevice() }
        }
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, queue, hardware)
        hardwareListener = hardware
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

    /// The running flag belongs to the device, and the device can be replaced: follow the default one.
    private func attachDevice() {
        for (id, block) in deviceListeners {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain)
            AudioObjectRemovePropertyListenerBlock(id, &address, DispatchQueue.main, block)
        }
        deviceListeners = []
        guard var address = Optional(AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)) else { return }
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr,
              device != kAudioObjectUnknown else { handler?(); return }
        let running: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor in self?.handler?() }
        }
        AudioObjectAddPropertyListenerBlock(device, &address, DispatchQueue.main, running)
        deviceListeners = [(device, running)]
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
        if let hardware = hardwareListener {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultInputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain)
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, DispatchQueue.main, hardware)
            hardwareListener = nil
        }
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
