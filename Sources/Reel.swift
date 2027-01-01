import SwiftUI

/// The time everything runs on. Only the demo recorder ever changes it.
enum Clock { nonisolated(unsafe) static var now: () -> Date = { Date() } }

/// Layered hills in morning or night light, drawn here so the screenshots use nobody else's picture.
struct Landscape: View {
    let night: Bool, frame: CGRect          // the recorded area, in this view's coordinates

    var body: some View {
        Canvas { g, size in
            func rgb(_ h: Int) -> Color { Color(nsColor: Theme.rgb(h)) }
            let sky = night ? [rgb(0x0B1030), rgb(0x2A2A66), rgb(0x6A4A86), rgb(0xB56C86)] : [rgb(0x8FBFE0), rgb(0xC9DCE8), rgb(0xFBE3CF), rgb(0xF9BFA0)]
            g.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(Gradient(colors: sky), startPoint: .zero, endPoint: CGPoint(x: 0, y: frame.minY + frame.height * 0.8)))
            if night {
                var seed: UInt64 = 7
                func random() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 33) / Double(1 << 31) }
                for _ in 0..<260 {
                    let r = 0.5 + random() * 0.9
                    g.fill(Path(ellipseIn: CGRect(x: random() * size.width, y: random() * (frame.minY + frame.height * 0.5), width: r * 2, height: r * 2)), with: .color(.white.opacity(0.25 + random() * 0.6)))
                }
            }
            let c = CGPoint(x: frame.minX + frame.width * 0.87, y: frame.minY + frame.height * (night ? 0.13 : 0.36)), r: CGFloat = night ? 26 : 44
            g.fill(Path(ellipseIn: CGRect(x: c.x - r * 5, y: c.y - r * 5, width: r * 10, height: r * 10)),
                   with: .radialGradient(Gradient(colors: [(night ? Color.white : rgb(0xFFF3DC)).opacity(0.45), .clear]), center: c, startRadius: r * 0.6, endRadius: r * 5))
            g.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)), with: .color(night ? rgb(0xF4EFE2) : rgb(0xFFF8EA)))
            let hills = night ? [0x7A5688, 0x54437C, 0x3A3468, 0x252650, 0x151937, 0x0B0E22] : [0xE3B5AE, 0xBFA0B4, 0x8F8DB0, 0x64789F, 0x406180, 0x274658]
            for (i, h) in hills.enumerated() {
                let n = Double(i), base = frame.minY + frame.height * (0.47 + 0.095 * n)
                var p = Path()
                p.move(to: CGPoint(x: 0, y: size.height))
                for x in stride(from: 0.0, through: size.width + 4, by: 4) {
                    let u = (x - frame.minX) / 100
                    let y = sin(u * (0.55 + 0.07 * n) + n * 1.9) * 30 + sin(u * 1.35 + n * 2.7) * 13 + sin(u * 3.1 + n * 4.1) * 4
                    p.addLine(to: CGPoint(x: x, y: base + y))
                }
                p.addLine(to: CGPoint(x: size.width, y: size.height))
                g.fill(p, with: .linearGradient(Gradient(colors: [rgb(h), rgb(h).opacity(0.86)]), startPoint: CGPoint(x: 0, y: base - 40), endPoint: CGPoint(x: 0, y: base + 200)))
            }
        }
        .ignoresSafeArea()
    }
}

private final class Scene: ObservableObject { @Published var night = false }

private struct Backdrop: View {
    @ObservedObject var scene: Scene
    let frame: CGRect
    var body: some View {
        ZStack {
            Landscape(night: false, frame: frame)
            Landscape(night: true, frame: frame).opacity(scene.night ? 1 : 0)
        }
        .animation(.easeInOut(duration: 0.8), value: scene.night)
    }
}

/// Saves what is on screen in one area, from the given window down, about 15 times a second.
private final class Recorder: @unchecked Sendable {
    typealias Grab = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
    let grab = unsafeBitCast(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"), to: Grab.self)
    let area: CGRect, window: UInt32, dir: URL
    private let lock = NSLock(), writers = DispatchGroup(), slots = DispatchSemaphore(value: 12)
    private var running = false

    init(area: CGRect, window: Int, dir: URL) { self.area = area; self.window = UInt32(window); self.dir = dir }

    private var on: Bool { get { lock.withLock { running } } set { lock.withLock { running = newValue } } }

    func still(_ name: String) {
        guard let i = grab(area, 8 | 4, window, 1)?.takeRetainedValue() else { return }
        try? NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name + ".png"))
    }

    func start(_ clip: String) {
        let folder = dir.appendingPathComponent(clip)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        on = true
        writers.enter()
        Thread.detachNewThread { [self] in
            var times: [Double] = [], n = 0
            while on {
                let t = CACurrentMediaTime()
                if let i = grab(area, 8 | 4, window, 1)?.takeRetainedValue() {
                    times.append(t)
                    let url = folder.appendingPathComponent(String(format: "%04d.png", n)); n += 1
                    slots.wait(); writers.enter()
                    DispatchQueue.global(qos: .userInitiated).async { [self] in
                        let w = Int(area.width * 1.25), h = Int(area.height * 1.25)
                        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
                        c.interpolationQuality = .high
                        c.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h))
                        try? NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])?.write(to: url)
                        slots.signal(); writers.leave()
                    }
                }
                Thread.sleep(forTimeInterval: max(0.001, 1.0 / 15 - (CACurrentMediaTime() - t)))
            }
            var list = ""
            for (i, t) in times.enumerated() { list += String(format: "file '%04d.png'\nduration %.4f\n", i, i + 1 < times.count ? times[i + 1] - t : 0.07) }
            try? list.write(to: folder.appendingPathComponent("list.txt"), atomically: true, encoding: .utf8)
            writers.leave()
        }
    }

    func stop() async {
        on = false
        await withCheckedContinuation { c in writers.notify(queue: .main) { c.resume() } }
    }
}

extension AppDelegate {
    /// Plays the widget on sample data and records it: `--reel <folder>`.
    func reel(to dir: URL) {
        Task {
            func pause(_ s: Double) async { try? await Task.sleep(for: .milliseconds(Int(s * 1000))) }
            await model.start()
            let screen = NSScreen.main!, f = screen.visibleFrame
            let area = NSRect(x: (f.midX - 300).rounded(), y: f.maxY - min(820, f.height), width: 600, height: min(820, f.height))
            let scene = Scene()
            let backdrop = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            backdrop.isReleasedWhenClosed = false
            backdrop.contentView = NSHostingView(rootView: Backdrop(scene: scene, frame: CGRect(x: area.minX - screen.frame.minX, y: screen.frame.maxY - area.maxY, width: area.width, height: area.height)))
            backdrop.level = .floating
            backdrop.orderFrontRegardless()

            panel = makePanel()
            panel.level = .floating
            panel.ignoresMouseEvents = true         // the real pointer stays out of the picture
            model.makeKey = { self.panel.makeKey() }
            model.openURL = { _ in true }
            model.showAllDay = true; model.showNotes = true; model.quiet = false; model.appearance = .light
            model.forecast = Forecast(symbol: "cloud.sun", temperature: 7, days: [model.today: DayWeather(symbol: "cloud.sun", high: 9, low: 3, sunrise: 8, sunset: 16.4)])
            home = NSPoint(x: area.midX - Self.size.width / 2, y: area.maxY)
            panel.setFrameTopLeftPoint(home)
            panel.orderFrontRegardless()
            model.objectWillChange.receive(on: RunLoop.main).sink { _ in self.fit() }.store(in: &bag)

            let arrow = NSCursor.arrow, pointer = NSWindow(contentRect: NSRect(origin: .zero, size: arrow.image.size), styleMask: .borderless, backing: .buffered, defer: false)
            pointer.isReleasedWhenClosed = false
            pointer.isOpaque = false; pointer.backgroundColor = .clear; pointer.ignoresMouseEvents = true
            pointer.contentView = NSImageView(image: arrow.image)
            pointer.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
            var at = CGPoint(x: 400, y: 330)
            @MainActor func place(_ p: CGPoint) {       // card coordinates
                at = p
                pointer.setFrameOrigin(NSPoint(x: panel.frame.minX + Theme.margin + p.x - arrow.hotSpot.x, y: panel.frame.maxY - Theme.margin - p.y - arrow.image.size.height + arrow.hotSpot.y))
            }
            @MainActor func glide(_ x: CGFloat, _ y: CGFloat) async {
                let from = at, steps = max(8, Int(hypot(x - from.x, y - from.y) / 11))
                for i in 1...steps {
                    let t = Double(i) / Double(steps), e = t * t * (3 - 2 * t)
                    place(CGPoint(x: from.x + (x - from.x) * e, y: from.y + (y - from.y) * e))
                    await pause(0.016)
                }
            }
            @MainActor func press(_ x: CGFloat, _ y: CGFloat) async { await glide(x, y); await pause(0.12); await click(x, y) }
            @MainActor func bar(_ s: Section) -> CGFloat {
                let order: [Section] = [.agenda, .notes, .reminders], i = order.firstIndex(of: s)!
                let above = model.section.map { order.firstIndex(of: $0)! < i } ?? false
                return 374 + CGFloat(i) * Theme.bar + (above ? Accordion.height(model) : 0)
            }
            @MainActor func type(_ s: String) async {
                for c in s { (panel.firstResponder as? NSTextView)?.insertText(String(c), replacementRange: NSRange(location: NSNotFound, length: 0)); await pause(0.05) }
            }
            place(at); pointer.orderFrontRegardless()
            await pause(1)

            let quartz = CGRect(x: area.minX, y: NSScreen.screens[0].frame.maxY - area.maxY, width: area.width, height: area.height)
            let film = Recorder(area: quartz, window: pointer.windowNumber, dir: dir), photo = Recorder(area: quartz, window: panel.windowNumber, dir: dir)
            photo.still("light")

            film.start("accordion")
            await pause(0.5)
            for s in [Section.agenda, .notes, .reminders] { await press(150, bar(s)); await pause(0.9) }
            await press(150, bar(.reminders)); await glide(400, 330); await pause(0.5)
            await film.stop()

            film.start("calendar")
            await pause(0.3)
            await press(319, 42); await press(284, 42)
            await press(60, 42); await pause(0.2); await press(60, 42); await pause(0.2)
            await press(170, 305); await press(70, 237); await pause(0.3)
            await press(250, 42)
            await glide(184, 218); withAnimation(.easeOut(duration: 0.15)) { model.peeked = model.today }
            await pause(1.6); withAnimation(.easeOut(duration: 0.15)) { model.peeked = nil }
            await glide(400, 330); await pause(0.4)
            await film.stop()

            film.start("quick-add")
            await pause(0.3)
            await press(279, bar(.reminders)); await type("Call the bank Monday 10:00"); await pause(0.9)
            (panel.firstResponder as? NSTextView)?.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            await pause(1.1)
            await press(150, bar(.reminders)); await glide(400, 330); await pause(0.4)
            await film.stop()

            await press(150, bar(.agenda)); await glide(400, 330); await pause(0.3); photo.still("timeline")
            film.start("themes")
            await pause(0.8)
            scene.night = true; model.appearance = .dark; await pause(1.8)
            withAnimation(.smooth(duration: 0.45)) { model.quiet = true }; await pause(1.6)
            withAnimation(.smooth(duration: 0.45)) { model.quiet = false }; await pause(1.4)
            scene.night = false; model.appearance = .light; await pause(1.3)
            await film.stop()
            scene.night = true; model.appearance = .dark; await pause(1.2); photo.still("dark")
            NSApp.terminate(nil)
        }
    }
}
