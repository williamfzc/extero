// Native macOS History window for ExteroApp (Tearoom monochrome aesthetic).
// Supports single-day hourly breakdown plus 7-day and 30-day trends with cached history reads.

import ExteroCore
import SwiftUI

struct DetailWindowView: View {
    @ObservedObject var model: AppModel

    enum Mode: String, CaseIterable {
        case day = "单日", week = "近 7 天", month = "近 30 天"
    }

    @State private var mode: Mode = .day
    @State private var selectedDate = TimelineStore.dateString(for: Date())
    @State private var selectedHour: Int?
    @State private var selectedApp: String?
    @State private var showEvents = false
    @State private var daySegments: [TimelineSegment] = []
    @State private var dayEvents: [StateEvent] = []
    @State private var daySummary = DaySummary(date: "")
    @State private var hourlyBuckets: [HourlyBucket] = []
    @State private var rangeSummary: RangeSummary?
    @State private var cachedHistory: [String: DaySummary] = [:]
    @State private var cachedAppTotals: [String: [String: Double]] = [:]
    @State private var cachedToday = TimelineStore.dateString(for: Date())

    private var today: String { TimelineStore.dateString(for: Date()) }

    var body: some View {
        VStack(spacing: 0) {
            topRail
            Theme.hairline
            kpiStrip
            Theme.hairline
            chartSection
            Theme.hairline
            bottomSplit
        }
        .frame(minWidth: 680, minHeight: 500)
        .background(Theme.bg)
        .onAppear { reload() }
        .onChange(of: mode) { _, _ in resetSelectionAndReload() }
        .onChange(of: selectedDate) { _, _ in resetSelectionAndReload() }
        .onChange(of: model.summary.totalTrackedSeconds) { _, _ in reload(liveOnly: true) }
    }

    private var topRail: some View {
        HStack(spacing: 12) {
            Picker("", selection: $mode) {
                ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 240)
            Spacer()
            if mode == .day {
                HStack(spacing: 6) {
                    Theme.railButton("chevron.left") { shiftDay(-1) }
                    Text(selectedDate)
                        .font(.system(size: 12, weight: .medium)).monospacedDigit()
                        .foregroundStyle(Theme.ink).frame(width: 82)
                    Theme.railButton("chevron.right") { shiftDay(1) }.disabled(selectedDate >= today)
                    if selectedDate != today {
                        Button("今天") { selectedDate = today }
                            .buttonStyle(.plain).font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Theme.accent).padding(.leading, 4)
                    }
                }
            } else if let r = rangeSummary {
                Text("\(r.startDate) 至 \(r.endDate)（有记录 \(r.trackedDays)/\(r.daysCount) 天）")
                    .font(.system(size: 11)).monospacedDigit().foregroundStyle(Theme.muted)
                Theme.railButton("arrow.clockwise") {
                    cachedHistory.removeAll()
                    cachedAppTotals.removeAll()
                    reload()
                }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10).background(Theme.railBg)
    }

    private var kpiStrip: some View {
        let r = rangeSummary
        return HStack(spacing: 0) {
            Theme.metricCell("已记录", DisplayFormatting.formatCompact(mode == .day ? daySummary.totalTrackedSeconds : (r?.totalTrackedSeconds ?? 0)))
            Theme.metricCell("活跃", DisplayFormatting.formatCompact(mode == .day ? daySummary.activeSeconds : (r?.activeSeconds ?? 0)), accent: true)
            Theme.metricCell("通话", DisplayFormatting.formatCompact(mode == .day ? daySummary.duplexAudioSeconds : (r?.duplexAudioSeconds ?? 0)))
            Theme.metricCell("空闲", DisplayFormatting.formatCompact(mode == .day ? daySummary.idleSeconds : (r?.idleSeconds ?? 0)))
            Theme.metricCell("离开", DisplayFormatting.formatCompact(mode == .day ? daySummary.awaySeconds : (r?.awaySeconds ?? 0)))
            Theme.metricCell("切屏", "\(mode == .day ? daySummary.appSwitchCount : (r?.appSwitchCount ?? 0)) 次")
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    private var chartSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Theme.sectionLabel(mode == .day ? "24 小时分布" : "每日趋势")
                Spacer()
                if mode == .day, let h = selectedHour {
                    Button("清除 \(String(format: "%02d:00", h))") { selectedHour = nil }
                        .buttonStyle(.plain).font(.system(size: 10, weight: .medium)).foregroundStyle(Theme.accent)
                }
                HStack(spacing: 8) {
                    Theme.legendDot(Theme.accent, "活跃")
                    Theme.legendDot(Theme.muted, "空闲")
                    Theme.legendDot(Theme.awayBar, "离开")
                }
            }
            if mode == .day { hourlyChart } else { dailyChart }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }

    private var hourlyChart: some View {
        let peak = max(60.0, hourlyBuckets.map { $0.activeSeconds + $0.idleSeconds + $0.awaySeconds }.max() ?? 60.0)
        return HStack(alignment: .bottom, spacing: 3) {
            ForEach(hourlyBuckets, id: \.hour) { b in
                let sel = selectedHour == b.hour
                VStack(spacing: 3) {
                    Theme.stackedBar(active: b.activeSeconds, idle: b.idleSeconds, away: b.awaySeconds, peak: peak, highlighted: sel)
                    Text(b.hour % 3 == 0 ? String(format: "%02d", b.hour) : "")
                        .font(.system(size: 9)).monospacedDigit().foregroundStyle(sel ? Theme.ink : Theme.faint).frame(height: 11)
                }
                .frame(maxWidth: .infinity).contentShape(Rectangle())
                .onTapGesture { selectedHour = sel ? nil : b.hour }
                .help("\(String(format: "%02d:00", b.hour)) · 活跃 \(DisplayFormatting.formatCompact(b.activeSeconds)) · 空闲 \(DisplayFormatting.formatCompact(b.idleSeconds)) · 离开 \(DisplayFormatting.formatCompact(b.awaySeconds))")
            }
        }
    }

    private var dailyChart: some View {
        let days = rangeSummary?.days ?? []
        let peak = max(60.0, days.map { $0.activeSeconds + $0.idleSeconds + $0.awaySeconds }.max() ?? 60.0)
        return HStack(alignment: .bottom, spacing: days.count > 10 ? 2 : 6) {
            ForEach(Array(days.enumerated()), id: \.element.date) { idx, d in
                let showLabel = days.count <= 7 || idx == days.count - 1 || (idx % 6 == 0 && days.count - 1 - idx >= 3)
                VStack(spacing: 3) {
                    Theme.stackedBar(active: d.activeSeconds, idle: d.idleSeconds, away: d.awaySeconds, peak: peak, highlighted: d.date == today)
                    Text(showLabel ? String(d.date.suffix(5)) : "")
                        .font(.system(size: 9)).monospacedDigit().foregroundStyle(Theme.faint).frame(height: 11)
                }
                .frame(maxWidth: .infinity).contentShape(Rectangle())
                .onTapGesture { openDay(d.date) }
                .help("\(d.date) · 活跃 \(DisplayFormatting.formatCompact(d.activeSeconds)) · 通话 \(DisplayFormatting.formatCompact(d.duplexAudioSeconds)) · 离开 \(DisplayFormatting.formatCompact(d.awaySeconds))")
            }
        }
    }

    private var bottomSplit: some View {
        HStack(spacing: 0) {
            appsColumn.frame(width: 230)
            Rectangle().fill(Theme.border).frame(width: 1)
            detailColumn.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var appsColumn: some View {
        let apps = mode == .day ? daySummary.topApps : (rangeSummary?.topApps ?? [])
        let peak = max(1.0, apps.first?.seconds ?? 1.0)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Theme.sectionLabel(mode == .day ? "应用排行" : "周期应用排行")
                Spacer()
                if mode == .day && selectedApp != nil {
                    Button("清除") { selectedApp = nil }
                        .buttonStyle(.plain).font(.system(size: 10, weight: .medium)).foregroundStyle(Theme.accent)
                }
            }
            if apps.isEmpty {
                Theme.emptyText("暂无数据")
            } else {
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(apps, id: \.app) { item in
                            let sel = mode == .day && selectedApp == item.app
                            Theme.appBarRow(name: item.app, seconds: item.seconds, peak: peak, nameWidth: 82, valueWidth: 42, selected: sel)
                                .padding(.vertical, 3).padding(.horizontal, 4)
                                .background(sel ? Theme.surfaceSubtle : .clear, in: RoundedRectangle(cornerRadius: 4))
                                .contentShape(Rectangle())
                                .onTapGesture { if mode == .day { selectedApp = sel ? nil : item.app } }
                        }
                    }
                }
            }
        }
        .padding(14)
    }

    private var detailColumn: some View {
        VStack(alignment: .leading, spacing: 8) {
            if mode == .day {
                HStack {
                    Button("时间明细") { showEvents = false }
                        .buttonStyle(.plain).font(.system(size: 11, weight: showEvents ? .regular : .semibold)).foregroundStyle(showEvents ? Theme.muted : Theme.ink)
                    Text("·").foregroundStyle(Theme.faint)
                    Button("重要动态") { showEvents = true }
                        .buttonStyle(.plain).font(.system(size: 11, weight: showEvents ? .semibold : .regular)).foregroundStyle(showEvents ? Theme.ink : Theme.muted)
                    Spacer()
                    if let app = selectedApp { Text(app).font(.system(size: 10)).foregroundStyle(Theme.accent) }
                }
                if showEvents { eventsList } else { segmentsList }
            } else {
                Theme.sectionLabel("每日汇总")
                rangeDaysList
            }
        }
        .padding(14)
    }

    @ViewBuilder private var rangeDaysList: some View {
        let tracked = (rangeSummary?.days ?? []).filter { $0.totalTrackedSeconds > 0 }
        if tracked.isEmpty {
            Theme.emptyText("暂无数据")
        } else {
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(Array(tracked.reversed()), id: \.date) { d in
                        Theme.rangeDayRow(d).onTapGesture { openDay(d.date) }
                    }
                }
            }
        }
    }

    @ViewBuilder private var segmentsList: some View {
        let filtered = DisplayFormatting.filterSegments(daySegments, date: selectedDate, app: selectedApp, hour: selectedHour)
        if filtered.isEmpty {
            Theme.emptyText("当前筛选下无记录")
        } else {
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(Array(filtered.reversed().enumerated()), id: \.offset) { _, seg in
                        Theme.segmentRow(seg)
                    }
                }
            }
        }
    }

    @ViewBuilder private var eventsList: some View {
        let filtered = dayEvents.filter { evt in
            selectedHour.map { Calendar.current.component(.hour, from: evt.timestamp) == $0 } ?? true
        }
        if filtered.isEmpty {
            Theme.emptyText("无重要动态")
        } else {
            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(Array(filtered.reversed().enumerated()), id: \.offset) { _, evt in
                        Theme.eventRow(evt, label: model.eventLabel(for: evt.kind)).padding(.vertical, 2)
                    }
                }
            }
        }
    }

    private func reload(liveOnly: Bool = false) {
        let live = model.liveTodaySnapshot
        if live.date != cachedToday {
            cachedHistory.removeAll()
            cachedAppTotals.removeAll()
            cachedToday = live.date
        }
        if mode == .day {
            if liveOnly && selectedDate != live.date { return }
            let loaded = selectedDate == live.date ? nil : model.store.loadDay(dateString: selectedDate)
            daySegments = loaded?.segments ?? live.segments
            dayEvents = loaded?.events ?? live.events
            daySummary = DaySummaryBuilder.build(date: selectedDate, segments: daySegments, events: dayEvents)
            hourlyBuckets = DaySummaryBuilder.hourlyBreakdown(segments: daySegments)
        } else {
            rangeSummary = DisplayFormatting.buildCachedRange(
                daysCount: mode == .week ? 7 : 30,
                store: model.store,
                live: live,
                cachedHistory: &cachedHistory,
                cachedAppTotals: &cachedAppTotals
            )
        }
    }

    private func resetSelectionAndReload() {
        selectedHour = nil
        selectedApp = nil
        reload()
    }

    private func openDay(_ date: String) {
        selectedDate = date
        mode = .day
    }

    private func shiftDay(_ delta: Int) {
        if let next = DisplayFormatting.shiftDate(selectedDate, by: delta, maxDate: today) {
            selectedDate = next
        }
    }
}
