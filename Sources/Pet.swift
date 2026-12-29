import AppKit

enum Mood { case asleep, calm, busy, waiting }

/// The buddy: one sprite per mood. Moves as little as possible.
final class PetView: NSView {
    static let pixel: CGFloat = 3
    static let size = NSSize(width: 16 * pixel, height: 17 * pixel)

    var mood: Mood = .asleep { didSet { if mood != oldValue { needsDisplay = true } } }
    var onMove: ((NSPoint) -> Void)?
    var onDrop: (() -> Void)?
    var onHover: (() -> Void)?

    private var breathIn = false
    private var blinking = false
    private var ticks = 0
    private var nextBlink = 8
    private var grab: NSPoint?
    /// The sprites in the app, or the user's own set if there is a sprite.png in the data folder.
    private let sprites: [String: NSImage] = {
        let own = FileManager.default.fileExists(atPath: dataDir.appendingPathComponent("sprite.png").path)
        guard let dir = own ? dataDir : Bundle.main.resourceURL else { return [:] }
        let names = ["sprite", "sprite-blink", "sprite-asleep", "sprite-busy", "sprite-busy-blink", "sprite-waiting"]
        return Dictionary(uniqueKeysWithValues: names.compactMap { name in
            NSImage(contentsOf: dir.appendingPathComponent("\(name).png")).map { (name, $0) }
        })
    }()

    /// How much of the view's top may hang off the screen: the rows left empty by
    /// every sprite, minus the room the "!" needs beside the head.
    private(set) lazy var overhang: CGFloat = {
        let empty = sprites.values.map { image -> CGFloat in
            guard let data = image.tiffRepresentation, let rep = NSBitmapImageRep(data: data) else { return 0 }
            let first = (0..<rep.pixelsHigh).first { y in
                (0..<rep.pixelsWide).contains { (rep.colorAt(x: $0, y: y)?.alphaComponent ?? 0) > 0 }
            } ?? 0
            let scale = min(bounds.width / image.size.width, (bounds.height - Self.pixel) / image.size.height)
            return bounds.height - image.size.height * scale * (1 - CGFloat(first) / CGFloat(rep.pixelsHigh))
        }.min() ?? 0
        return max(0, (empty - 10).rounded(.down))
    }()

    /// The sprite for the current mood; moods without one use sprite.png.
    private var image: NSImage? {
        let name = switch mood {
        case .asleep: "sprite-asleep"
        case .busy: blinking && sprites["sprite-busy-blink"] != nil ? "sprite-busy-blink" : "sprite-busy"
        case .waiting: "sprite-waiting"
        case .calm: blinking ? "sprite-blink" : "sprite"
        }
        return sprites[name] ?? sprites["sprite"]
    }

    static let waitingColor = NSColor(srgbRed: 1, green: 0.62, blue: 0.39, alpha: 1)

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Called twice a second; redraws only when something changes.
    func tick() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        ticks += 1
        if ticks % 4 == 0 { breathIn.toggle(); needsDisplay = true }
        if blinking { blinking = false; needsDisplay = true }
        if ticks >= nextBlink {
            blinking = true
            nextBlink = ticks + Int.random(in: 8...18)
            needsDisplay = true
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let p = Self.pixel
        if let image {
            NSGraphicsContext.current?.imageInterpolation = .none
            let scale = min(bounds.width / image.size.width, (bounds.height - p) / image.size.height)
            let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
            let x = (bounds.width - size.width) / 2, y = bounds.height - size.height
            // Breathing: the feet (bottom 1/16) stay put, the rest sinks by a whole point to keep edges sharp.
            let feet = size.height / 16, source = image.size.height / 16
            func part(_ rect: NSRect, from: NSRect) {
                image.draw(in: rect, from: from, operation: .sourceOver, fraction: 1, respectFlipped: true,
                           hints: [.interpolation: NSImageInterpolation.none.rawValue])
            }
            part(NSRect(x: x, y: bounds.height - feet, width: size.width, height: feet),
                 from: NSRect(x: 0, y: 0, width: image.size.width, height: source))
            part(NSRect(x: x, y: y + (breathIn ? 1 : 0), width: size.width, height: size.height - feet),
                 from: NSRect(x: 0, y: source, width: image.size.width, height: image.size.height - source))
        }
        if mood == .waiting {
            Self.waitingColor.setFill()
            // 12 points tall, at the top of the part that is always on screen.
            NSRect(x: 13 * p, y: overhang, width: 4, height: 6).fill()
            NSRect(x: 13 * p, y: overhang + 8, width: 4, height: 4).fill()
        }
    }

    // MARK: Mouse

    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { onHover?() }
    override func mouseDown(with event: NSEvent) { grab = event.locationInWindow }
    override func mouseDragged(with event: NSEvent) {
        guard let grab else { return }
        let mouse = NSEvent.mouseLocation
        onMove?(NSPoint(x: mouse.x - grab.x, y: mouse.y - grab.y))
    }
    override func mouseUp(with event: NSEvent) { grab = nil; onDrop?() }
    var isDragging: Bool { grab != nil }
}
