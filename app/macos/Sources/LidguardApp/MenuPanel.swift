import AppKit
import Charts
import LidguardKit
import SwiftUI

/// The menu: 300 pt wide in the system's menu material, in the spec's order (header, last switch-off, readings with
/// the last hour, fans, lengths, guard, commands, safety line). It draws the fold's view and decides nothing.
struct MenuPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    /// For snapshots: a view to draw without a model's live data.
    var fixed: MenuView?
    var fixedHistory: HistorySeries?

    var body: some View {
        let v = fixed ?? model.view
        VStack(alignment: .leading, spacing: 0) {
            Header(v: v, toggle: { model.toggle($0) })
            if let quiet = v.quiet {
                Text(quiet).font(.system(size: 11)).foregroundStyle(.secondary).padding(.top, 2).padding(.leading, 38)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let alert = v.alert {
                AlertCardView(card: alert, perform: perform).padding(.top, 10)
            }
            Separator()
            SectionHeader(Copy.Section.readings)
            if let rows = v.readings {
                ForEach(rows.indices, id: \.self) { i in ReadingRowView(row: rows[i], stale: v.stale) }
                if let checked = v.checked {
                    Text(checked).font(.system(size: 11)).monospacedDigit()
                        .foregroundStyle(v.stale ? Band.hot.colour : .secondary).padding(.top, 2)
                }
                if let history = fixedHistory ?? model.hourHistory, history.points.count > 1 {
                    Sparkline(series: history, thresholds: model.snapshot?.thresholds ?? Thresholds()).padding(.top, 8)
                }
            } else if let note = v.readingsNote {
                Text(note).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let fans = v.fans, !(fans.rows.isEmpty && v.key != .off && v.key != .timed && v.key != .indefinite) {
                Separator()
                FansSection(fans: fans)
            }
            Separator()
            SectionHeader(Copy.Section.keepRunning)
            if let blocked = v.blocked {
                Text("Not available now. \(blocked)").font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true).padding(.bottom, 4)
            }
            ForEach(v.lengths, id: \.label) { row in
                MenuRow(label: row.label, shortcut: KeyEquivalent(row.key), checked: row.active, working: row.working,
                        disabled: row.disabled) { perform(.switchOn(row.length)) }
            }
            if v.offRow {
                MenuRow(label: Copy.Command.off, shortcut: ".", disabled: v.key == .working) { perform(.switchOff) }
            }
            if let guardRow = v.guardRow {
                Separator()
                SectionHeader(Copy.Section.guardSection)
                if let note = v.guardNote {
                    Text(note).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, 2)
                }
                MenuRow(label: guardRow.label) { perform(guardRow.action) }
            }
            Separator()
            MenuRow(label: Copy.Command.history, shortcut: "h", disabled: fixed == nil && !(model.snapshot?.historyEnabled ?? false)) {
                openHistory()
            }
            MenuRow(label: Copy.Command.openLog, shortcut: "l") { perform(.openLog) }
            MenuRow(label: Copy.Command.settings, shortcut: ",") { perform(.openSettings) }
            MenuRow(label: Copy.Command.quit, shortcut: "q", help: v.toggle.on ? Copy.quitHelpWhileOn : nil) {
                NSApp.terminate(nil)
            }
            if v.safety {
                Separator()
                Text(Copy.safetyLine).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let note = model.actionNote, fixed == nil {
                copyText(note).font(.system(size: 11)).foregroundStyle(.secondary).padding(.top, 6)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(width: 300, alignment: .leading)
        .onAppear { if fixed == nil { model.menuOpen = true } }
        .onDisappear { if fixed == nil { model.menuOpen = false } }
    }

    private func perform(_ action: MenuAction) {
        guard fixed == nil else { return }
        switch action {
        case .openSettings:
            NSApp.activate(ignoringOtherApps: true)
            openSettings()
        case .installGuard:
            FirstRunState.shared.step = 2
            model.openWindow?("first-run")
        default:
            model.perform(action)
        }
    }

    private func openHistory() {
        guard fixed == nil else { return }
        NSApp.activate(ignoringOtherApps: true)
        openWindow(id: "history")
    }
}

// MARK: - parts

/// The landing page's thermal scale under the battery's reading: mint up to the warm mark, amber at it, coral at the
/// switch-off mark, ticks at both, and the reading as a mark. Hidden from VoiceOver: the row says the reading and band.
struct ThermalScaleBar: View {
    let scale: ThermalScale
    var body: some View {
        let warm = scale.position(scale.warm), hot = scale.position(scale.hot)
        VStack(alignment: .leading, spacing: 1) {
            GeometryReader { geo in
                let w = geo.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(LinearGradient(stops: [
                        .init(color: Color("thermal-cool", bundle: .main), location: 0),
                        .init(color: Color("thermal-mint", bundle: .main), location: max(0, warm - 0.2)),
                        .init(color: Color("thermal-warm", bundle: .main), location: warm),
                        .init(color: Color("thermal-hot", bundle: .main), location: hot),
                        .init(color: Color("thermal-hot", bundle: .main), location: 1),
                    ], startPoint: .leading, endPoint: .trailing))
                    .frame(height: 4)
                    ForEach([warm, hot], id: \.self) { x in
                        Rectangle().fill(Color.primary.opacity(0.55)).frame(width: 1, height: 9).offset(x: w * x)
                    }
                    RoundedRectangle(cornerRadius: 1).fill(Color.primary)
                        .overlay(RoundedRectangle(cornerRadius: 1).strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 1))
                        .frame(width: 5, height: 11).offset(x: w * scale.position(scale.value) - 2.5)
                }
                .frame(height: 11)
            }
            .frame(height: 11)
            GeometryReader { geo in
                let w = geo.size.width
                ZStack(alignment: .topLeading) {
                    Text("\(Int(scale.warm))").foregroundStyle(Band.warm.colour).offset(x: w * warm - 14)
                    Text("\(Int(scale.hot)) °C").foregroundStyle(Band.hot.colour).offset(x: w * hot + 3)
                }
                .font(Fonts.mono(9.5))
            }
            .frame(height: 12)
        }
        .accessibilityHidden(true)
    }
}

private struct Header: View {
    let v: MenuView
    let toggle: (Bool) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            StateTile(v: v)
            VStack(alignment: .leading, spacing: 1) {
                Text(v.header).font(Fonts.heading(13.5))
                if !v.second.isEmpty {
                    copyText(v.second).font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            SwiftUI.Toggle("Lid-closed running", isOn: Binding(get: { v.toggle.on }, set: { toggle($0) }))
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
                .disabled(v.toggle.disabled)
                .help(v.toggle.hint ?? "")
                .accessibilityLabel("Lid-closed running")
                .accessibilityValue(v.toggle.on ? "on" : "off")
                .accessibilityHint(v.toggle.hint ?? "")
        }
    }
}

/// The guard on a night tile: awake while lidguard is on, asleep while it is off or cooling, in greys when the guard
/// is not answering; ringed in the guard's mint while on, amber while a reading runs warm, coral after a switch-off.
private struct StateTile: View {
    let v: MenuView
    var body: some View {
        let kind = v.glyph.kind
        let asleep = [.off, .cooling].contains(kind)
        let ring: Color
        switch (v.tileTint, kind) {
        case (_, .heatWarning), (_, .batteryWarning): ring = Color("thermal-warm", bundle: .main)
        case (.accent, _): ring = Color("thermal-mint", bundle: .main)
        case (.amber, _): ring = Color("tile-trip", bundle: .main)
        case (.grey, _): ring = Color.primary.opacity(0.18)
        }
        return RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(Color("night", bundle: .main))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(ring, lineWidth: 1.5))
            .frame(width: 38, height: 38)
            .overlay(PixelImage(name: asleep ? "mascot-blink" : "mascot", scale: 2, night: true, grey: kind == .unhealthy))
            .opacity(v.glyph.opacity < 1 ? 0.6 : 1)
            .accessibilityHidden(true)
    }
}

struct SectionHeader: View {
    let title: String
    init(_ title: String) { self.title = title }
    var body: some View {
        Text(title.uppercased()).font(Fonts.mono(10, medium: true)).tracking(0.8).foregroundStyle(.secondary).padding(.bottom, 6)
            .accessibilityAddTraits(.isHeader)
    }
}

struct Separator: View {
    var body: some View { Divider().padding(.top, 10).padding(.bottom, 6) }
}

private struct ReadingRowView: View {
    let row: ReadingRow
    let stale: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                PixelImage(name: row.icon.sprite).frame(width: 16)
                Text(row.label).font(.system(size: 13)).lineLimit(1).fixedSize()
                Spacer(minLength: 4)
                Text(row.value).font(Fonts.mono(12.5, medium: true)).foregroundStyle(row.absent ? .secondary : .primary)
                    .lineLimit(1).minimumScaleFactor(0.85)
                HStack(spacing: 4) {
                    if let band = row.band {
                        BandMark(band: band)
                        Text(band.word).font(Fonts.mono(10.5, medium: true)).foregroundStyle(band.colour)
                    }
                }
                .frame(width: 58, alignment: .leading)
            }
            .frame(height: 24)
            if let scale = row.scale { ThermalScaleBar(scale: scale).padding(.leading, 24).padding(.trailing, 66).padding(.bottom, 4) }
        }
        .opacity(stale ? 0.55 : 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.accessibilityLabel)
    }
}

private struct AlertCardView: View {
    let card: AlertCard
    let perform: (MenuAction) -> Void
    var body: some View {
        HStack(spacing: 0) {
            Rectangle().fill(card.grey ? Color.secondary : Color("tile-trip", bundle: .main)).frame(width: 3)
            VStack(alignment: .leading, spacing: 3) {
                Text(card.title).font(.system(size: 12, weight: .semibold))
                if let reason = card.reason { copyText(reason).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true) }
                if let todo = card.todo {
                    copyText(todo).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 6) {
                    ForEach(card.buttons.indices, id: \.self) { i in
                        let b = card.buttons[i]
                        if b.primary {
                            Button(b.label) { perform(b.action) }.buttonStyle(.borderedProminent).controlSize(.small)
                        } else {
                            Button(b.label) { perform(b.action) }.buttonStyle(.bordered).controlSize(.small)
                        }
                    }
                }
                .padding(.top, 4)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color.primary.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .accessibilityElement(children: .contain)
    }
}

/// A menu row: 22 pt high, a checkmark column, the label, the shortcut on the right, the system's hover highlight
/// (a 6 pt rounded rectangle inset 5 pt).
struct MenuRow: View {
    let label: String
    var shortcut: KeyEquivalent?
    var checked = false
    var working = false
    var disabled = false
    var help: String?
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(checked ? "✓" : "").font(.system(size: 12)).frame(width: 14, alignment: .leading)
                Text(label).font(.system(size: 13))
                Spacer()
                if working {
                    ProgressView().controlSize(.mini).accessibilityLabel("working")
                } else if let shortcut {
                    Text(Self.symbol(shortcut)).font(.system(size: 12)).foregroundStyle(hover && !disabled ? Color.white.opacity(0.8) : Color.secondary.opacity(0.7))
                }
            }
            .padding(.horizontal, 5)
            .frame(height: 22)
            .contentShape(Rectangle())
            .foregroundStyle(hover && !disabled ? Color.white : (disabled ? Color.secondary.opacity(0.6) : Color.primary))
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(hover && !disabled ? Color.accentColor : .clear))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, -5)
        .disabled(disabled)
        .onHover { hover = $0 }
        .modifier(OptionalShortcut(key: shortcut))
        .help(help ?? "")
        .accessibilityLabel(label)
        .accessibilityAddTraits(checked ? [.isSelected] : [])
    }

    static func symbol(_ key: KeyEquivalent) -> String {
        "⌘" + String(key.character).uppercased()
    }
}

private struct OptionalShortcut: ViewModifier {
    let key: KeyEquivalent?
    func body(content: Content) -> some View {
        if let key { content.keyboardShortcut(key, modifiers: .command) } else { content }
    }
}

// MARK: - fans

private struct FansSection: View {
    @Environment(AppModel.self) private var model
    let fans: FansView
    @State private var rpm: Double = 0
    @State private var edited = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(Copy.Section.fans)
            ForEach(fans.rows, id: \.id) { row in
                HStack(spacing: 8) {
                    PixelImage(name: "row-fan").frame(width: 16)
                    Text(row.name).font(.system(size: 13))
                    Spacer(minLength: 6)
                    Text(row.value).font(Fonts.mono(12.5, medium: true))
                    Text(row.mode).font(.system(size: 11)).foregroundStyle(.secondary)
                        .frame(width: 62, alignment: .leading)
                }
                .frame(height: 24)
                .help(row.range)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(row.accessibilityLabel)
            }
            if fans.controllable, let range = range {
                HStack(spacing: 6) {
                    Text(Copy.Fans.setSpeed).font(.system(size: 12))
                    Slider(value: $rpm, in: Double(range.lowerBound)...Double(range.upperBound), step: 100) { _ in edited = true }
                        .controlSize(.mini)
                        .accessibilityLabel("Fan speed")
                        .accessibilityValue(Format.rpm(Int(rpm)))
                    Text(Format.rpm(Int(rpm))).font(.system(size: 12)).monospacedDigit().frame(width: 64, alignment: .trailing)
                }
                .padding(.top, 4)
                HStack(spacing: 6) {
                    Button("Hold") { Task { await model.holdFans(rpm: Int(rpm)) } }
                        .controlSize(.small).disabled(model.fanBusy)
                    Button(Copy.Fans.automatic) { Task { await model.fansAutomatic() } }
                        .controlSize(.small).disabled(model.fanBusy || model.snapshot?.heldFans == nil)
                    if model.fanBusy { ProgressView().controlSize(.mini) }
                }
                .padding(.top, 4)
                Text(Copy.Fans.oneControl).font(.system(size: 11)).foregroundStyle(.secondary).padding(.top, 4)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(Copy.fill(fans.note, ["minutes": "\(model.snapshot?.thresholds.entries["FAN_HOLD_MINUTES"]?.value ?? 30) min"]))
                .font(.system(size: 11)).foregroundStyle(.secondary).padding(.top, 4)
                .fixedSize(horizontal: false, vertical: true)
            if fans.canTurnOn {
                Button(Copy.Fans.turnOn) { model.openSettings(tab: "general") }
                    .buttonStyle(.link).font(.system(size: 11)).padding(.top, 2)
            }
        }
        .onAppear { if !edited { rpm = Double(model.snapshot?.heldFans?.rpm ?? range?.lowerBound ?? 0) } }
    }

    private var range: ClosedRange<Int>? {
        let ms = model.snapshot?.fans?.fans ?? []
        guard let lo = ms.map(\.min).min(), let hi = ms.map(\.max).max(), hi > lo else { return nil }
        return lo...hi
    }
}

// MARK: - the last hour

/// A sparkline of the last hour: the battery temperature as a line over the thermal pressure band, on and trip
/// events marked. Compact, no axes; VoiceOver reads a sentence.
struct Sparkline: View {
    let series: HistorySeries
    let thresholds: Thresholds

    var body: some View {
        let temps = series.points.compactMap(\.batteryC)
        let lo = (temps.min() ?? 30) - 1, hi = max((temps.max() ?? 40) + 1, lo + 4)
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(Copy.Section.lastHour).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                Spacer()
                if let max = temps.max() {
                    Text("Battery up to \(Format.temperature(max))").font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            Chart {
                ForEach(series.points) { p in
                    if let c = p.batteryC {
                        LineMark(x: .value("Time", p.date), y: .value("Battery", c))
                            .foregroundStyle(Color.primary.opacity(0.75))
                            .lineStyle(StrokeStyle(lineWidth: 1.2))
                            .interpolationMethod(.monotone)
                    }
                }
                ForEach(series.markedEvents) { e in
                    RuleMark(x: .value("Event", e.date))
                        .foregroundStyle(e.kind == .trip ? Band.hot.colour : (e.kind == .on ? Color.accentColor : Color.secondary))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: e.kind == .off ? [2, 2] : []))
                }
            }
            .chartXScale(domain: series.from...series.to)
            .chartYScale(domain: lo...hi)
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .frame(height: 30)
            ThermalStrip(series: series).frame(height: 4).clipShape(Capsule())
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibility)
    }

    private var accessibility: String {
        let temps = series.points.compactMap(\.batteryC)
        var s = "Last hour"
        if let lo = temps.min(), let hi = temps.max() {
            s += ", battery from \(Format.spoken(Format.temperature(lo))) to \(Format.spoken(Format.temperature(hi)))"
        }
        let worst = series.points.compactMap(\.thermal).max { $0.rank < $1.rank }
        if let worst { s += ", thermal pressure up to \(worst.rawValue)" }
        let trips = series.events.filter { $0.kind == .trip }.count
        if trips > 0 { s += ", \(trips) switch-off\(trips == 1 ? "" : "s") by the guard" }
        return s
    }
}

/// The thermal pressure as a strip of band colours over time.
struct ThermalStrip: View {
    let series: HistorySeries
    var body: some View {
        GeometryReader { geo in
            let span = max(1, series.to.timeIntervalSince(series.from))
            let step = TimeInterval(max(series.stepSeconds, 30))
            ZStack(alignment: .leading) {
                Rectangle().fill(Color.primary.opacity(0.06))
                ForEach(series.points) { p in
                    let x = CGFloat(p.date.timeIntervalSince(series.from) / span) * geo.size.width
                    let w = max(1, CGFloat(step / span) * geo.size.width)
                    Rectangle().fill(HistorySeries.band(p.thermal).colour.opacity(p.thermal == nil ? 0.35 : 1))
                        .frame(width: w).offset(x: x)
                }
            }
        }
        .accessibilityHidden(true)
    }
}
