import SwiftUI

final class PanelModel: ObservableObject {
    @Published var sessions: [Session] = []
    @Published var limits = Limits()
    @Published var expanded = false
    var open: (Session) -> Void = { _ in }
    var resized: () -> Void = {}
}

private let island = Color.black.opacity(0.4)
private let waitingOrange = Color(nsColor: PetView.waitingColor)
private let running = Color(.sRGB, red: 0.824, green: 0.600, blue: 0.133)
private let warning = Color(.sRGB, red: 0.929, green: 0.529, blue: 0.588)
private let claude = Color(.sRGB, red: 0.851, green: 0.467, blue: 0.341)         // Claude orange
private let dim = Color.white.opacity(0.7)

/// Hack Nerd Font if it is installed, else the system's monospaced font.
private let hasHack = NSFont(name: "Hack Nerd Font", size: 11) != nil
private func mono(_ size: CGFloat) -> Font {
    hasHack ? .custom("Hack Nerd Font", size: size) : .system(size: size, design: .monospaced)
}

/// Blurs what is behind a see-through window, as Ghostty does. AppKit has
/// no public call for a plain blur without a tint; if this one goes away, nothing happens.
func blurBackground(of window: NSWindow, radius: Int32) {
    typealias Connection = @convention(c) () -> Int32
    typealias SetBlur = @convention(c) (Int32, Int32, Int32) -> Int32
    let all = UnsafeMutableRawPointer(bitPattern: -2) // RTLD_DEFAULT
    guard window.windowNumber > 0, let connection = dlsym(all, "CGSMainConnectionID"),
          let setBlur = dlsym(all, "CGSSetWindowBackgroundBlurRadius") else { return }
    _ = unsafeBitCast(setBlur, to: SetBlur.self)(unsafeBitCast(connection, to: Connection.self)(),
                                                 Int32(window.windowNumber), radius)
}

struct PanelView: View {
    @ObservedObject var model: PanelModel
    static let width: CGFloat = 244
    private let maxRows = 12

    private var active: [Session] { model.sessions.filter { $0.rank < 2 } }
    private var napping: [Session] { model.sessions.filter { $0.rank == 2 } }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(greeting).foregroundStyle(.white).bold()
            if model.limits.windows.isEmpty {
                Text("no limits yet").foregroundStyle(dim)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(model.limits.windows) { limitRow($0) }
                }
            }
            if !model.sessions.isEmpty {
                Rectangle().fill(.white.opacity(0.18)).frame(height: 1)
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(active.prefix(maxRows)) { s in SessionRow(session: s) { model.open(s) } }
                    if !napping.isEmpty { nappingToggle }
                    if model.expanded {
                        ForEach(napping.prefix(maxRows)) { s in SessionRow(session: s) { model.open(s) } }
                    }
                }
            }
        }
        .font(mono(11))
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(width: Self.width, alignment: .leading)
        .background {
            let shape = RoundedRectangle(cornerRadius: 10)
            shape.fill(island)
            shape.strokeBorder(.white, lineWidth: 1)
        }
    }

    private var greeting: String {
        let waiting = active.filter { $0.state == "waiting" }.count
        let busy = active.count - waiting
        if waiting > 0 { return waiting == 1 ? "psst, someone needs you!" : "psst, \(waiting) need you!" }
        if busy > 0 { return busy == 1 ? "one's busy, all good" : "\(busy) are busy, all good" }
        return model.sessions.isEmpty ? "nobody here... zzz" : "all quiet... zzz"
    }

    private func limitRow(_ limit: Limit) -> some View {
        let expired = limit.resetsAt < Date()
        let percent = expired ? 0 : limit.percent
        let short = ["5 hours": "5h", "7 days": "7d"][limit.id] ?? "$"
        return HStack(spacing: 0) {
            Text(short).foregroundStyle(dim).frame(width: 20, alignment: .leading)
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.2))
                Capsule().fill(percent >= 80 ? warning : claude).frame(width: percent > 0 ? max(4, 88 * min(percent, 100) / 100) : 0)
            }
            .frame(width: 88, height: 4)
            Text(expired ? "new" : "\(Int(percent.rounded()))%").foregroundStyle(.white).frame(width: 40, alignment: .trailing)
            Spacer(minLength: 4)
            Text(expired ? "" : resetText(limit.resetsAt)).foregroundStyle(dim).font(mono(10)).fixedSize()
        }
        .accessibilityElement(children: .combine)
    }

    private var nappingToggle: some View {
        Text("\(model.expanded ? "▾" : "▸") \(napping.count) napping")
            .foregroundStyle(dim).padding(.vertical, 3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { model.expanded.toggle(); model.resized() }
            .accessibilityAddTraits(.isButton)
    }
}

/// One line per session; hovering swaps the age for model, context and cost.
private struct SessionRow: View {
    let session: Session
    let open: () -> Void
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 7) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(session.name).foregroundStyle(session.rank < 2 ? .white : .white.opacity(0.75)).lineLimit(1)
            Spacer(minLength: 2)
            Text(hovered ? details : status).foregroundStyle(session.state == "waiting" && !hovered ? waitingOrange : dim)
                .font(mono(10)).fixedSize()
        }
        .padding(.vertical, 3)
        .background(RoundedRectangle(cornerRadius: 5).fill(.white.opacity(hovered ? 0.12 : 0)).padding(.horizontal, -5))
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .onTapGesture { if session.canOpen { open() } }
        .accessibilityAddTraits(session.canOpen ? .isButton : [])
    }

    private var color: Color {
        session.state == "waiting" ? waitingOrange : session.state == "busy" ? running : .white.opacity(0.3)
    }

    private var status: String { session.state == "shell" ? "shell \(age(session.since))" : age(session.since) }

    private var details: String {
        var parts: [String] = []
        if let model = session.model { parts.append(model.lowercased()) }
        if let percent = session.contextPercent { parts.append("\(Int(percent.rounded()))%") }
        else if let tokens = session.contextTokens, tokens > 0 { parts.append("\(Int((tokens / 1000).rounded()))k") }
        if let cost = session.cost, cost >= 0.01 { parts.append(String(format: "≈$%.2f", cost)) }
        return parts.isEmpty ? status : parts.joined(separator: " ")
    }
}

func age(_ date: Date) -> String {
    let s = Int(max(0, -date.timeIntervalSinceNow))
    if s < 60 { return "\(s)s" }
    if s < 3600 { return "\(s / 60)m" }
    if s < 86400 { return "\(s / 3600)h" }
    return "\(s / 86400)d"
}

func resetText(_ date: Date) -> String {
    let time = date.formatted(date: .omitted, time: .shortened)
    return Calendar.current.isDateInToday(date) ? time : "\(date.formatted(.dateTime.weekday(.abbreviated))) \(time)"
}
