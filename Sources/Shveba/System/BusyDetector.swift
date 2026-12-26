import CoreAudio
import CoreMediaIO
import IOKit.pwr_mgt

enum BusyReason { case call, screenSharing }

/// Tells whether you are on a call or sharing the screen, whichever app does it.
/// It only reads the system's "in use" flags, which needs no permission; nothing is ever captured.
enum BusyDetector {
    static func reason(calls: Bool, sharing: Bool) -> BusyReason? {
        if calls, microphoneInUse || cameraInUse || webCallConnected { return .call }
        if sharing, screenIsCaptured { return .screenSharing }
        return nil
    }

    /// Chromium holds a named power assertion while a WebRTC connection is live. That covers browser calls, and
    /// apps built on it such as Slack and Discord, even when you are muted and the microphone is off.
    private static var webCallConnected: Bool {
        var assertions: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&assertions) == kIOReturnSuccess,
              let byProcess = assertions?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return false }
        return byProcess.values.joined().contains {
            ($0[kIOPMAssertionNameKey] as? String)?.contains("WebRTC has active PeerConnections") == true
        }
    }

    /// The window server's own record of whether anything is capturing the screen. It has no public
    /// equivalent, so it is looked up by name, and without it sharing simply goes unnoticed.
    private static let screenWatcher: (@convention(c) () -> Bool)? = {
        let everywhere = UnsafeMutableRawPointer(bitPattern: -2)
        return dlsym(everywhere, "CGSIsScreenWatcherPresent").map { unsafeBitCast($0, to: (@convention(c) () -> Bool).self) }
    }()

    private static var screenIsCaptured: Bool { screenWatcher?() ?? false }

    private static var microphoneInUse: Bool {
        var list = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        let system = AudioObjectID(kAudioObjectSystemObject)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &list, 0, nil, &size) == noErr, size > 0 else { return false }
        var processes = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &list, 0, nil, &size, &processes) == noErr else { return false }

        return processes.contains { process in
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyIsRunningInput,
                mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            var running: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            return AudioObjectGetPropertyData(process, &address, 0, nil, &size, &running) == noErr && running != 0
                && !isListeningForSiri(process)
        }
    }

    /// "Hey Siri" opens the microphone whenever any sound plays, which would make music look like a call.
    private static func isListeningForSiri(_ process: AudioObjectID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyBundleID,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var identifier: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(process, &address, 0, nil, &size, &identifier) == noErr else { return false }
        return identifier?.takeRetainedValue() as String? == "com.apple.CoreSpeech"
    }

    private static var cameraInUse: Bool {
        var list = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
        let system = CMIOObjectID(kCMIOObjectSystemObject)
        var size: UInt32 = 0, used: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(system, &list, 0, nil, &size) == noErr, size > 0 else { return false }
        var devices = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        guard CMIOObjectGetPropertyData(system, &list, 0, nil, size, &used, &devices) == noErr else { return false }

        return devices.contains { device in
            var address = CMIOObjectPropertyAddress(
                mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere),
                mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeWildcard),
                mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementWildcard))
            var running: UInt32 = 0, used: UInt32 = 0
            let size = UInt32(MemoryLayout<UInt32>.size)
            return CMIOObjectGetPropertyData(device, &address, 0, nil, size, &used, &running) == noErr && running != 0
        }
    }
}
