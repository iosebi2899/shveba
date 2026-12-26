#if SNAPSHOT
import AppKit
import MetalKit
import ServiceManagement
import ShvebaCore
import SwiftUI

/// Development only (`scripts/build.sh --snapshot`): writes what the app draws to PNG files.
///   Shveba --frames <folder> <backdrop> <seconds> <time,time,...>   water only, off screen
///   Shveba --live <folder> <eyes|stand> <time,time,...>             the real break screen
///   Shveba --ui <folder>                                            menu panel and settings
///   Shveba --controls <skip|snooze|esc|call>                        starts a break and ends it that way
///   Shveba --watch <seconds>                                        prints when the timers pause and why
///   Shveba --still <folder>                                         the break screen with Reduce Motion
///   Shveba --cycles <count>                                         memory after each of several short breaks
///   Shveba --login                                                  turns "Open at login" on and off again
///   Shveba --menu <folder>                                          opens the panel from the menu bar item
///   Shveba --panel                                                  CPU use with the menu panel open and closed
enum Snapshot {
    static func runIfRequested() {
        let args = CommandLine.arguments
        guard args.count > 1, args[1].hasPrefix("--"), args[1] != "--menu" else { return }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let folder = URL(fileURLWithPath: args.count > 2 ? args[2] : ".")
        Task {
            do {
                switch args[1] {
                case "--frames": try await frames(folder, Backdrop(rawValue: args[3])!, Double(args[4])!, times(args[5]))
                case "--live": try await live(folder, BreakKind(rawValue: args[3])!, times(args[4]))
                case "--ui": try await ui(folder)
                case "--panel": try await panel()
                case "--controls": try await controls(args[2])
                case "--watch": try await watch(Double(args[2])!)
                case "--still": try await live(folder, .eyes, [0.4, 4], isStill: true)
                case "--cycles": try await cycles(Int(args[2])!)
                case "--login": try await login()
                default: print("Unknown option")
                }
            } catch { print("Failed:", error) }
            exit(0)
        }
        app.run()
    }

    /// SwiftUI may keep a closed menu bar panel alive, so this hides one without destroying it.
    private static func panel() async throws {
        let preferences = Preferences(), engine = BreakEngine(preferences: preferences)
        let window = NSWindow(contentViewController: NSHostingController(rootView: MenuPanel(preferences: preferences, engine: engine)))
        for state in ["open", "closed", "open again", "closed again"] {
            if state.hasPrefix("open") { window.orderFrontRegardless() } else { window.orderOut(nil) }
            try await Task.sleep(for: .seconds(1.5))
            let start = clock(), updates = engine.updateCount
            try await Task.sleep(for: .seconds(5))
            print(String(format: "Panel %@: %.2f%% CPU, %d updates in 5 s", state, Double(clock() - start) / Double(CLOCKS_PER_SEC) / 5 * 100, engine.updateCount - updates))
        }
    }

    /// Runs inside the finished app: clicks its menu bar item and captures the panel.
    static func clickMenuBarItemIfRequested(_ engine: BreakEngine) {
        let args = CommandLine.arguments
        guard args.count > 2, args[1] == "--menu" else { return }
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            @MainActor func panel() -> NSWindow? { NSApp.windows.first { $0.isVisible && $0.frame.height > 150 } }
            func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
                var value: CFTypeRef?
                let error = AXUIElementCopyAttributeValue(element, name as CFString, &value)
                if error != .success { print("  \(name): error \(error.rawValue)") }
                return value
            }
            let pressByAccessibility: () -> Void = {
                guard let bar = attribute(AXUIElementCreateApplication(getpid()), "AXExtrasMenuBar"),
                      let items = attribute(bar as! AXUIElement, "AXChildren") as? [AXUIElement], let item = items.first else { return print("  no item") }
                print("  press:", AXUIElementPerformAction(item, "AXPress" as CFString).rawValue)
            }
            for step in ["open", "closed"] {
                pressByAccessibility()
                try? await Task.sleep(for: .seconds(1))
                let updates = engine.updateCount
                try? await Task.sleep(for: .seconds(3))
                print("Should be \(step): panel \(panel() == nil ? "not visible" : "visible"), \(engine.updateCount - updates) updates in 3 s")
                if step == "open", let panel = panel(), let image = capture(panel.windowNumber) { try? write(image, URL(fileURLWithPath: args[2]), "menubar-panel") }
            }
            exit(0)
        }
    }

    private static func times(_ list: String) -> [Double] { list.split(separator: ",").compactMap { Double($0) } }

    private static func frames(_ folder: URL, _ backdrop: Backdrop, _ duration: Double, _ times: [Double]) async throws {
        var start = Date.now
        let resources = try await WaterResources.load()
        print("Shaders and glyphs: \(Int(-start.timeIntervalSinceNow * 1000)) ms")
        start = .now
        let screen = NSScreen.main!
        let size = CGSize(width: screen.frame.width * 2, height: screen.frame.height * 2)
        guard let image = BackdropImage.make(backdrop, for: screen),
              let renderer = WaterRenderer(resources: resources, image: image, pixels: size, isStill: false, isRaining: Preferences().showsRain) else { return print("No renderer") }
        print("Backdrop: \(Int(-start.timeIntervalSinceNow * 1000)) ms")
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: Int(size.width), height: Int(size.height), mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        let target = resources.device.makeTexture(descriptor: descriptor)!
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear

        var gpu: [Double] = [], cpu: [Double] = [], pending = times[...]
        for frame in 0...Int(times.max()! * 60) {
            let t = Double(frame) / 60, left = Int((duration - max(0, t - 2)).rounded(.up))
            let begin = CACurrentMediaTime()
            renderer.show(String(format: "%d:%02d", max(0, left) / 60, max(0, left) % 60))
            if t >= duration + 2 { renderer.leave() }
            let commands = renderer.render(into: pass, dt: 1.0 / 60)!
            cpu.append(CACurrentMediaTime() - begin)
            wait(commands)
            gpu.append(commands.gpuEndTime - commands.gpuStartTime)
            if let next = pending.first, t >= next {
                pending.removeFirst()
                var bytes = [UInt8](repeating: 0, count: target.width * target.height * 4)
                target.getBytes(&bytes, bytesPerRow: target.width * 4, from: MTLRegionMake2D(0, 0, target.width, target.height), mipmapLevel: 0)
                let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
                let context = CGContext(data: &bytes, width: target.width, height: target.height, bitsPerComponent: 8, bytesPerRow: target.width * 4, space: BackdropImage.colorSpace, bitmapInfo: info)!
                try write(context.makeImage()!, folder, String(format: "frame-%05.2f", next))
            }
        }
        gpu.sort(); cpu.sort()
        print(String(format: "Per frame: GPU median %.2f ms, p95 %.2f ms; CPU median %.2f ms, p95 %.2f ms", gpu[gpu.count / 2] * 1000, gpu[gpu.count * 95 / 100] * 1000, cpu[cpu.count / 2] * 1000, cpu[cpu.count * 95 / 100] * 1000))
    }

    private static func live(_ folder: URL, _ kind: BreakKind, _ times: [Double], isStill: Bool = false) async throws {
        let presenter = BreakPresenter(preferences: Preferences())
        if isStill { presenter.reducesMotion = { true } }
        var ended = false
        presenter.present(kind) { _ in ended = true }
        while presenter.windows.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        let start = Date.now
        print("Displays: \(NSScreen.screens.count), break windows: \(presenter.windows.count)")
        for time in times {
            try await Task.sleep(for: .seconds(max(0, time + start.timeIntervalSinceNow)))
            if ended { print("Break had ended by \(time) s, windows left: \(presenter.windows.count)"); continue }
            for (i, window) in presenter.windows.enumerated() {
                if let image = capture(window.windowNumber) { try write(image, folder, String(format: "\(isStill ? "still" : "live")-%05.2f-display\(i + 1)", time)) }
            }
        }
        print("Ended:", ended)
    }

    private static func controls(_ action: String) async throws {
        let preferences = Preferences(), engine = BreakEngine(preferences: preferences)
        engine.startBreak(.eyes)
        try await Task.sleep(for: .seconds(4))
        guard let window = engine.presenter.windows.first else { return print("\(action): no break window") }
        let start = Date.now
        switch action {
        case "esc":
            print("Keyboard goes to the break window:", window.isKeyWindow)
            if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53) { NSApp.sendEvent(event) }
        case "call": break
        default:
            // The two buttons sit side by side at the foot of the screen.
            let point = CGPoint(x: window.frame.width / 2 + (action == "skip" ? 72 : -72), y: window.frame.height * 0.075 + 18)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { NSApp.postEvent(event, atStart: false) }
            }
        }
        while engine.activeBreak != nil, -start.timeIntervalSinceNow < 8 { try await Task.sleep(for: .milliseconds(20)) }
        print(String(format: "%@: %@ after %.1f s, next eye break in %.0f s, busy: %@", action, engine.activeBreak == nil ? "closed" : "STILL OPEN",
                     -start.timeIntervalSinceNow, engine.schedule.remaining(until: .eyes), String(describing: engine.busy)))
        try await Task.sleep(for: .seconds(1))
        let used = clock()
        try await Task.sleep(for: .seconds(4))
        print(String(format: "Afterwards: %.2f%% CPU", Double(clock() - used) / Double(CLOCKS_PER_SEC) / 4 * 100))
    }

    private static func cycles(_ count: Int) async throws {
        let presenter = BreakPresenter(preferences: Preferences())
        for i in 0...count {
            if i > 0 {
                var ended = false
                presenter.present(i.isMultiple(of: 2) ? .stand : .eyes) { _ in ended = true }
                try await Task.sleep(for: .seconds(4))
                presenter.cancel()
                while !ended { try await Task.sleep(for: .milliseconds(20)) }
            }
            try await Task.sleep(for: .seconds(2))
            var info = task_vm_info_data_t()
            var size = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
            withUnsafeMutablePointer(to: &info) { pointer in
                _ = pointer.withMemoryRebound(to: integer_t.self, capacity: Int(size)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &size) }
            }
            print("After \(i) breaks: \(info.phys_footprint / 1_048_576) MB, windows alive: \(NSApp.windows.count)")
            fflush(stdout)
        }
    }

    private static func watch(_ seconds: Double) async throws {
        let engine = BreakEngine(preferences: Preferences()), start = Date.now
        var last = "", remaining = engine.schedule.remaining(until: .stand)
        while -start.timeIntervalSinceNow < seconds {
            engine.update()
            let state = String(describing: engine.busy), left = engine.schedule.remaining(until: .stand)
            if state != last {
                print(String(format: "%5.1f s  busy: %@, timer %@", -start.timeIntervalSinceNow, state, left < remaining ? "running" : "not moving"))
                fflush(stdout)
                last = state
            }
            remaining = left
            try await Task.sleep(for: .seconds(0.5))
        }
        print("Stand timer moved \(Int(engine.schedule.standInterval - remaining)) s in \(Int(seconds)) s")
    }

    private static func login() async throws {
        let item = SMAppService.mainApp
        func name(_ status: SMAppService.Status) -> String { ["not registered", "enabled", "requires approval", "not found"][status.rawValue] }
        let before = item.status
        print("Before:", name(before))
        try item.register()
        print("Turned on:", name(item.status))
        try await Task.sleep(for: .seconds(2))
        if before != .enabled { try await item.unregister() }
        print("Restored:", name(item.status))
    }

    private static func ui(_ folder: URL) async throws {
        let preferences = Preferences(), engine = BreakEngine(preferences: preferences)
        let views: [(String, AnyView)] = [
            ("menu", AnyView(MenuPanel(preferences: preferences, engine: engine))),
            ("settings", AnyView(SettingsView(preferences: preferences, engine: engine))),
        ]
        for (name, view) in views {
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.orderFrontRegardless()
            try await Task.sleep(for: .seconds(1))
            if let image = capture(window.windowNumber) { try write(image, folder, name) }
            window.orderOut(nil)
        }
    }

    private static func wait(_ commands: MTLCommandBuffer) { commands.waitUntilCompleted() }

    /// An app may capture its own windows without Screen Recording permission.
    private static func capture(_ window: Int) -> CGImage? {
        typealias Function = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return nil }
        return unsafeBitCast(symbol, to: Function.self)(.null, 8, UInt32(window), 1)?.takeRetainedValue()
    }

    private static func write(_ image: CGImage, _ folder: URL, _ name: String) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: folder.appending(path: name + ".png"))
        print("Wrote \(name).png")
    }
}
#endif
