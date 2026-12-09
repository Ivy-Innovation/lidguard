import Charts
import LidguardKit
import SwiftUI

/// The History window: 24 h or 7 d of the guard's readings from `lidguard history --json`, as four stacked charts on
/// one time axis (thermal pressure band, battery temperature, charge, fan speed), with the on, off and trip events
/// marked on each and the spans while on shaded.
struct HistoryWindow: View {
    @Environment(AppModel.self) private var model
    @State private var range: HistorySeries.Range = .day
    @State private var series: HistorySeries?
    @State private var error: String?
    @State private var loading = false
    var fixed: HistorySeries?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Picker("Range", selection: $range) {
                    Text(HistorySeries.Range.day.title).tag(HistorySeries.Range.day)
                    Text(HistorySeries.Range.week.title).tag(HistorySeries.Range.week)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 160)
                .accessibilityLabel("Range")
                if loading { ProgressView().controlSize(.small) }
                Spacer()
                if let s = shown { Summary(series: s) }
            }
            if let s = shown, s.points.count > 0 {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        Panel(title: Copy.History.thermal) { ThermalChart(series: s) }
                        Panel(title: Copy.History.battery) {
                            LineChart(series: s, value: { $0.batteryC }, unit: " °C", rules: batteryRules, domain: nil)
                        }
                        Panel(title: Copy.History.charge) {
                            LineChart(series: s, value: { $0.chargePct.map(Double.init) }, unit: "%", rules: [], domain: 0...100)
                        }
                        if s.points.contains(where: { $0.fanRPM != nil }) {
                            Panel(title: Copy.History.fan) {
                                LineChart(series: s, value: { $0.fanRPM.map(Double.init) }, unit: " rpm", rules: [], domain: nil)
                            }
                        }
                        Legend()
                    }
                    .padding(.bottom, 8)
                }
            } else if let error {
                Text(error).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if !loading {
                Text(Copy.History.empty).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(16)
        .frame(minWidth: 640, minHeight: 560)
        .task(id: range) { await load() }
        .onAppear { WindowTracker.shared.open += 1; model.updateActivationPolicy() }
        .onDisappear { WindowTracker.shared.open -= 1; model.updateActivationPolicy() }
    }

    private var shown: HistorySeries? { fixed ?? series }

    private var batteryRules: [(String, Double, Band)] {
        let t = model.snapshot?.thresholds ?? Thresholds()
        return [("warm mark", Double(t["BATTERY_WARM_C"]), .warm), ("limit", Double(t["BATTERY_HOT_C"]), .hot)]
    }

    private func load() async {
        guard fixed == nil else { return }
        loading = true
        defer { loading = false }
        switch await model.loadHistory(range) {
        case .success(let s):
            series = s
            error = nil
        case .failure(.unavailable):
            series = nil
            error = Copy.History.unavailable
        case .failure(.unreadable(let detail)):
            series = nil
            error = "lidguard history gave output this app does not understand: \(detail)."
        }
    }
}

private struct Panel<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title.uppercased()).font(Fonts.mono(10, medium: true)).tracking(0.8).foregroundStyle(.secondary).accessibilityAddTraits(.isHeader)
            content
        }
    }
}

private struct Summary: View {
    let series: HistorySeries
    var body: some View {
        let trips = series.trips
        var parts: [String] = []
        parts.append(trips == 0 ? "No switch-off by the guard" : "\(trips) switch-off\(trips == 1 ? "" : "s") by the guard")
        if let max = series.batteryMax { parts.append("battery up to \(Format.temperature(max))") }
        return Text(parts.joined(separator: ", ") + ".").font(.system(size: 12)).foregroundStyle(.secondary).monospacedDigit()
    }
}

/// The time axis every chart shares: the 24-hour clock over a day, the date over a week.
private func timeAxis(_ series: HistorySeries) -> some AxisContent {
    let week = series.to.timeIntervalSince(series.from) > 2 * 86400
    return AxisMarks(values: .automatic(desiredCount: 6)) { value in
        AxisGridLine()
        AxisTick()
        AxisValueLabel {
            if let d = value.as(Date.self) { Text(week ? Format.day(d) : Format.clock(d)).font(.system(size: 10)) }
        }
    }
}

/// A y-axis label in a fixed-width column, so the four charts share one plot width.
private func yLabel(_ s: String) -> some View {
    Text(s).font(.system(size: 9)).monospacedDigit().frame(width: 58, alignment: .leading)
}

/// The marks every chart carries: the spans while on, and the on, off and trip events.
private struct EventMarks: ChartContent {
    let series: HistorySeries
    var body: some ChartContent {
        ForEach(Array(series.onSpans.enumerated()), id: \.offset) { _, span in
            RectangleMark(xStart: .value("On", span.start), xEnd: .value("Off", span.end))
                .foregroundStyle(Color.accentColor.opacity(0.08))
        }
        ForEach(series.markedEvents) { e in
            RuleMark(x: .value("Event", e.date))
                .foregroundStyle(colour(e.kind))
                .lineStyle(StrokeStyle(lineWidth: e.kind == .trip ? 1.5 : 1, dash: e.kind == .off ? [3, 3] : []))
                .accessibilityLabel(e.label)
                .accessibilityValue(Format.clock(e.date))
        }
    }

    func colour(_ kind: HistorySeries.EventKind) -> Color {
        switch kind {
        case .trip: return Band.hot.colour
        case .on: return .accentColor
        default: return .secondary
        }
    }
}

private struct ThermalChart: View {
    let series: HistorySeries
    var body: some View {
        let step = TimeInterval(max(series.stepSeconds, 30))
        Chart {
            EventMarks(series: series)
            ForEach(series.points) { p in
                RectangleMark(xStart: .value("From", p.date), xEnd: .value("To", p.date.addingTimeInterval(step)),
                              yStart: .value("Low", 0), yEnd: .value("Level", Double((p.thermal?.rank ?? 0) + 1)))
                    .foregroundStyle(HistorySeries.band(p.thermal).colour.opacity(p.thermal == nil ? 0.3 : 0.85))
                    .accessibilityLabel(Format.clock(p.date))
                    .accessibilityValue(p.thermal?.rawValue ?? "unread")
            }
        }
        .chartXScale(domain: series.from...series.to)
        .chartXAxis { timeAxis(series) }
        .chartYScale(domain: 0...5)
        .chartYAxis {
            AxisMarks(values: [1, 2, 3, 4, 5]) { v in
                AxisGridLine()
                AxisValueLabel {
                    if let i = v.as(Int.self), i >= 1, i <= 5 { yLabel(ThermalLevel.allCases[i - 1].rawValue) }
                }
            }
        }
        .frame(height: 90)
    }
}

private struct LineChart: View {
    let series: HistorySeries
    let value: (HistorySeries.Point) -> Double?
    let unit: String
    let rules: [(String, Double, Band)]
    let domain: ClosedRange<Double>?

    var body: some View {
        let values = series.points.compactMap(value)
        let chart = Chart {
            // the thermal scale behind the battery: amber from the warm mark, coral from the switch-off mark
            if rules.count == 2 {
                let top = max(rules[1].1 + 2, (values.max() ?? 0) + 1, domain?.upperBound ?? 0)
                RectangleMark(yStart: .value("warm", rules[0].1), yEnd: .value("hot", rules[1].1))
                    .foregroundStyle(Color("thermal-warm", bundle: .main).opacity(0.12))
                RectangleMark(yStart: .value("hot", rules[1].1), yEnd: .value("top", top))
                    .foregroundStyle(Color("thermal-hot", bundle: .main).opacity(0.12))
            }
            EventMarks(series: series)
            ForEach(series.points) { p in
                if let y = value(p) {
                    LineMark(x: .value("Time", p.date), y: .value("Value", y))
                        .foregroundStyle(Color.primary.opacity(0.8))
                        .lineStyle(StrokeStyle(lineWidth: 1.4))
                        .interpolationMethod(.monotone)
                        .accessibilityLabel(Format.clock(p.date))
                        .accessibilityValue("\(Int(y.rounded()))\(unit)")
                }
            }
            ForEach(rules.indices, id: \.self) { i in
                RuleMark(y: .value(rules[i].0, rules[i].1))
                    .foregroundStyle(rules[i].2.colour.opacity(0.8))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    .annotation(position: i == 0 ? .bottom : .top, alignment: .trailing) {
                        Text("\(rules[i].0) \(Int(rules[i].1))\(unit)").font(.system(size: 9)).foregroundStyle(rules[i].2.colour)
                    }
            }
        }
        .chartXScale(domain: series.from...series.to)
        .chartXAxis { timeAxis(series) }
        .chartYAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { v in
                AxisGridLine()
                AxisValueLabel { if let d = v.as(Double.self) { yLabel("\(Int(d))\(unit)") } }
            }
        }
        .frame(height: 110)
        if let domain {
            chart.chartYScale(domain: domain)
        } else {
            chart.chartYScale(domain: .automatic(includesZero: false))
        }
    }
}

private struct Legend: View {
    var body: some View {
        HStack(spacing: 14) {
            item(Color.accentColor.opacity(0.25), "On (shaded)")
            line(Color.accentColor, Copy.History.on, dash: false)
            line(.secondary, Copy.History.off, dash: true)
            line(Band.hot.colour, Copy.History.trip, dash: false)
            ForEach(Band.allCases, id: \.self) { b in
                HStack(spacing: 4) { BandMark(band: b); Text(b.word).font(.system(size: 11)).foregroundStyle(b.colour) }
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
    }

    private func item(_ c: Color, _ s: String) -> some View {
        HStack(spacing: 4) { RoundedRectangle(cornerRadius: 2).fill(c).frame(width: 12, height: 10); Text(s) }
    }

    private func line(_ c: Color, _ s: String, dash: Bool) -> some View {
        HStack(spacing: 4) {
            Path { p in p.move(to: CGPoint(x: 6, y: 0)); p.addLine(to: CGPoint(x: 6, y: 12)) }
                .stroke(c, style: StrokeStyle(lineWidth: 1.5, dash: dash ? [3, 2] : []))
                .frame(width: 12, height: 12)
            Text(s)
        }
    }
}
