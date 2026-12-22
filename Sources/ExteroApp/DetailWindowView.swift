// Native macOS History & Drill-Down window for ExteroApp (Tearoom monochrome aesthetic).
// Supports single-day hourly drill-down plus 7-day and 30-day trends directly from TimelineStore.

import ExteroCore
import SwiftUI

struct DetailWindowView: View {
    @ObservedObject var model: AppModel

    enum Mode: String, CaseIterable {
        case day = "单日下钻", week = "近 7 天", month = "近 30 天"
    }

    @State private var mode: Mode = .day
    @State private var selectedDate: String = TimelineStore.dateString(for: Date())
    @State private var selectedHour: Int?
    @State private var selectedApp: String?
    @State private var showEvents = false
    @State private var daySegments: [TimelineSegment] = []
    @State private var dayEvents: [StateEvent] = []
    @State private var daySummary = DaySummary(date: "")
    @State private var hourlyBuckets: [HourlyBucket] = []
    @State private var rangeSummary: RangeSummary?

    private var today: String { TimelineStore.dateString(for: Date()) }

    var body: some View {
        VStack(spacing: 0) {
            topRail; hairline; kpiStrip; hairline; chartSection; hairline; bottomSplit
        }
        .frame(minWidth: 680, minHeight: 500)
        .background(Theme.bg)
        .onAppear { reload() }
        .onChange(of: mode) { _, _ in selectedHour = nil; selectedApp = nil; reload() }
        .onChange(of: selectedDate) { _, _ in selectedHour = nil; selectedApp = nil; reload() }
        .onChange(of: model.summary.totalTrackedSeconds) { _, _ in
            if (mode == .day && selectedDate == today) || mode != .day { reload() }
        }
    }

    private var topRail: some View {
        HStack(spacing: 12) {
            Picker("", selection: $mode) {
                ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).labelsHidden().frame(width: 240)
            Spacer()
            if mode == .day {
                HStack(spacing: 6) {
                    railButton("chevron.left") { shiftDay(-1) }
                    Text(selectedDate).font(.system(size: 12, weight: .medium)).monospacedDigit().foregroundStyle(Theme.ink).frame(width: 82)
                    railButton("chevron.right") { shiftDay(1) }.disabled(selectedDate >= today)
                    if selectedDate != today {
                        Button("今天") { selectedDate = today }.buttonStyle(.plain).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.accent).padding(.leading, 4)
                    }
                }
            } else if let r = rangeSummary {
                Text("\(r.startDate) 至 \(r.endDate)（有记录 \(r.trackedDays)/\(r.daysCount) 天）").font(.system(size: 11)).monospacedDigit().foregroundStyle(Theme.muted)
                railButton("arrow.clockwise") { reload() }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10).background(Theme.railBg)
    }

    private var kpiStrip: some View {
        let r = rangeSummary
        return HStack(spacing: 0) {
            kpiCell("已记录", DisplayFormatting.formatCompact(mode == .day ? daySummary.totalTrackedSeconds : (r?.totalTrackedSeconds ?? 0)))
            kpiCell("活跃", DisplayFormatting.formatCompact(mode == .day ? daySummary.activeSeconds : (r?.activeSeconds ?? 0)), accent: true)
            kpiCell("通话", DisplayFormatting.formatCompact(mode == .day ? daySummary.duplexAudioSeconds : (r?.duplexAudioSeconds ?? 0)))
            kpiCell("空闲", DisplayFormatting.formatCompact(mode == .day ? daySummary.idleSeconds : (r?.idleSeconds ?? 0)))
            kpiCell("离开", DisplayFormatting.formatCompact(mode == .day ? daySummary.awaySeconds : (r?.awaySeconds ?? 0)))
            kpiCell("切屏", "\(mode == .day ? daySummary.appSwitchCount : (r?.appSwitchCount ?? 0)) 次")
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    private var chartSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                sectionLabel(mode == .day ? "24 小时分布（点击小时筛选明细）" : "每日分布（点击某一天进入下钻）")
                Spacer()
                if mode == .day, let h = selectedHour {
                    Button("清除 \(String(format: "%02d:00", h))") { selectedHour = nil }
                        .buttonStyle(.plain).font(.system(size: 10, weight: .medium)).foregroundStyle(Theme.accent)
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
                    stackedBar(active: b.activeSeconds, idle: b.idleSeconds, away: b.awaySeconds, peak: peak, highlighted: sel)
                    Text(b.hour % 3 == 0 ? String(format: "%02d", b.hour) : "").font(.system(size: 9)).monospacedDigit().foregroundStyle(sel ? Theme.ink : Theme.faint).frame(height: 11)
                }
                .frame(maxWidth: .infinity).contentShape(Rectangle()).onTapGesture { selectedHour = sel ? nil : b.hour }
                .help("\(String(format: "%02d:00", b.hour)) · 活跃 \(DisplayFormatting.formatCompact(b.activeSeconds)) · 空闲 \(DisplayFormatting.formatCompact(b.idleSeconds)) · 离开 \(DisplayFormatting.formatCompact(b.awaySeconds))")
            }
        }
    }

    private var dailyChart: some View {
        let days = rangeSummary?.days ?? []
        let peak = max(60.0, days.map { $0.activeSeconds + $0.idleSeconds + $0.awaySeconds }.max() ?? 60.0)
        return HStack(alignment: .bottom, spacing: days.count > 10 ? 2 : 6) {
            ForEach(days, id: \.date) { d in
                let showLabel = days.count <= 7 || d.date.hasSuffix("01") || d.date.hasSuffix("10") || d.date.hasSuffix("20") || d.date == today
                VStack(spacing: 3) {
                    stackedBar(active: d.activeSeconds, idle: d.idleSeconds, away: d.awaySeconds, peak: peak, highlighted: d.date == today)
                    Text(showLabel ? String(d.date.suffix(5)) : "").font(.system(size: 9)).monospacedDigit().foregroundStyle(Theme.faint).frame(height: 11)
                }
                .frame(maxWidth: .infinity).contentShape(Rectangle()).onTapGesture { selectedDate = d.date; mode = .day }
                .help("\(d.date) · 活跃 \(DisplayFormatting.formatCompact(d.activeSeconds)) · 通话 \(DisplayFormatting.formatCompact(d.duplexAudioSeconds)) · 离开 \(DisplayFormatting.formatCompact(d.awaySeconds))")
            }
        }
    }

    private func stackedBar(active: Double, idle: Double, away: Double, peak: Double, highlighted: Bool) -> some View {
        let h: CGFloat = 84
        return VStack(spacing: 0) {
            Spacer(minLength: 0)
            if away > 0 { Rectangle().fill(Theme.surfaceSubtle).frame(height: max(1, h * CGFloat(away / peak))) }
            if idle > 0 { Rectangle().fill(Theme.muted).frame(height: max(1, h * CGFloat(idle / peak))) }
            if active > 0 { Rectangle().fill(Theme.accent).frame(height: max(1, h * CGFloat(active / peak))) }
        }
        .frame(maxWidth: .infinity).frame(height: h)
        .background(highlighted ? Theme.surfaceSubtle : Theme.surface.opacity(0.35), in: RoundedRectangle(cornerRadius: 2))
        .overlay(RoundedRectangle(cornerRadius: 2).stroke(highlighted ? Theme.ink.opacity(0.45) : .clear, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 2))
    }

    private var bottomSplit: some View {
        HStack(spacing: 0) {
            appsColumn.frame(width: 230); Rectangle().fill(Theme.border).frame(width: 1)
            detailColumn.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var appsColumn: some View {
        let apps = mode == .day ? daySummary.topApps : (rangeSummary?.topApps ?? [])
        let peak = max(1.0, apps.first?.seconds ?? 1.0)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                sectionLabel(mode == .day ? "应用排行（点击筛选）" : "周期应用排行"); Spacer()
                if mode == .day && selectedApp != nil {
                    Button("清除") { selectedApp = nil }.buttonStyle(.plain).font(.system(size: 10, weight: .medium)).foregroundStyle(Theme.accent)
                }
            }
            if apps.isEmpty {
                Text("暂无数据").font(.system(size: 12)).foregroundStyle(Theme.faint).padding(.top, 8); Spacer()
            } else {
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(apps, id: \.app) { item in
                            let sel = mode == .day && selectedApp == item.app
                            HStack(spacing: 8) {
                                Text(item.app).font(.system(size: 11, weight: sel ? .semibold : .regular)).foregroundStyle(Theme.ink).lineLimit(1).frame(width: 82, alignment: .leading)
                                GeometryReader { geo in
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(Theme.surfaceSubtle).frame(height: 3)
                                        Capsule().fill(sel ? Theme.accent : Theme.ink).frame(width: max(2, geo.size.width * CGFloat(item.seconds / peak)), height: 3)
                                    }.frame(maxHeight: .infinity)
                                }.frame(height: 12)
                                Text(DisplayFormatting.formatCompact(item.seconds)).font(.system(size: 11)).monospacedDigit().foregroundStyle(Theme.muted).frame(width: 42, alignment: .trailing)
                            }
                            .padding(.vertical, 3).padding(.horizontal, 4)
                            .background(sel ? Theme.surfaceSubtle : .clear, in: RoundedRectangle(cornerRadius: 4))
                            .contentShape(Rectangle()).onTapGesture { if mode == .day { selectedApp = sel ? nil : item.app } }
                        }
                    }
                }
            }
        }.padding(14)
    }

    private var detailColumn: some View {
        VStack(alignment: .leading, spacing: 8) {
            if mode == .day {
                HStack {
                    Button("时间明细") { showEvents = false }.buttonStyle(.plain).font(.system(size: 11, weight: showEvents ? .regular : .semibold)).foregroundStyle(showEvents ? Theme.muted : Theme.ink)
                    Text("·").foregroundStyle(Theme.faint)
                    Button("重要动态") { showEvents = true }.buttonStyle(.plain).font(.system(size: 11, weight: showEvents ? .semibold : .regular)).foregroundStyle(showEvents ? Theme.ink : Theme.muted)
                    Spacer()
                    if let app = selectedApp { Text(app).font(.system(size: 10)).foregroundStyle(Theme.accent) }
                }
                if showEvents { eventsList } else { segmentsList }
            } else {
                sectionLabel("每日汇总（点击进入单日）")
                let activeDays = Array((rangeSummary?.days ?? []).filter { $0.totalTrackedSeconds > 0 }.reversed())
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(activeDays, id: \.date) { d in
                            HStack {
                                Text(d.date).font(.system(size: 11, design: .monospaced)).monospacedDigit().foregroundStyle(Theme.ink); Spacer()
                                Text("活跃 \(DisplayFormatting.formatCompact(d.activeSeconds))").font(.system(size: 11)).monospacedDigit().foregroundStyle(Theme.accent)
                                Text("通话 \(DisplayFormatting.formatCompact(d.duplexAudioSeconds))").font(.system(size: 11)).monospacedDigit().foregroundStyle(Theme.muted).frame(width: 68, alignment: .trailing)
                                Text("离开 \(DisplayFormatting.formatCompact(d.awaySeconds))").font(.system(size: 11)).monospacedDigit().foregroundStyle(Theme.faint).frame(width: 68, alignment: .trailing)
                            }.padding(.vertical, 5).padding(.horizontal, 6).contentShape(Rectangle()).onTapGesture { selectedDate = d.date; mode = .day }
                        }
                    }
                }
            }
        }.padding(14)
    }

    private var segmentsList: some View {
        let filtered = filteredSegments
        return Group {
            if filtered.isEmpty { Text("当前筛选下无记录").font(.system(size: 12)).foregroundStyle(Theme.faint).padding(.top, 8); Spacer() }
            else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(Array(filtered.reversed().enumerated()), id: \.offset) { _, seg in
                            HStack(spacing: 8) {
                                Text("\(DisplayFormatting.formatClock(seg.start))–\(DisplayFormatting.formatClock(seg.end))").font(.system(size: 11, design: .monospaced)).monospacedDigit().foregroundStyle(Theme.faint).frame(width: 82, alignment: .leading)
                                Text(DisplayFormatting.presenceLabel(seg.presence)).font(.system(size: 11)).foregroundStyle(seg.presence == .active ? Theme.accent : Theme.muted).frame(width: 30, alignment: .leading)
                                Text(seg.frontmostApp ?? "-").font(.system(size: 11)).foregroundStyle(Theme.ink).lineLimit(1)
                                if let cue = DisplayFormatting.audioCue(mode: seg.audioMode, micClients: seg.micClients, outputClients: []) { Text(cue).font(.system(size: 10)).foregroundStyle(Theme.muted).lineLimit(1) }
                                Spacer(); Text(DisplayFormatting.formatDuration(seg.durationSeconds)).font(.system(size: 11)).monospacedDigit().foregroundStyle(Theme.muted)
                            }.padding(.vertical, 3)
                        }
                    }
                }
            }
        }
    }

    private var eventsList: some View {
        let filtered = DisplayFormatting.filterDisplayEvents(dayEvents).filter { evt in
            guard let h = selectedHour else { return true }; return Calendar.current.component(.hour, from: evt.timestamp) == h
        }
        return Group {
            if filtered.isEmpty { Text("无重要动态").font(.system(size: 12)).foregroundStyle(Theme.faint).padding(.top, 8); Spacer() }
            else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(Array(filtered.reversed().enumerated()), id: \.offset) { _, evt in
                            HStack(spacing: 8) {
                                Text(DisplayFormatting.formatClock(evt.timestamp)).font(.system(size: 11, design: .monospaced)).monospacedDigit().foregroundStyle(Theme.faint)
                                Text(DisplayFormatting.eventLabel(evt.kind)).font(.system(size: 11)).foregroundStyle(Theme.ink); Spacer()
                                if let detail = DisplayFormatting.formatEventDetail(evt.detail) { Text(detail).font(.system(size: 11)).foregroundStyle(Theme.muted).lineLimit(1) }
                            }.padding(.vertical, 2)
                        }
                    }
                }
            }
        }
    }

    private var filteredSegments: [TimelineSegment] {
        daySegments.filter { seg in
            if let app = selectedApp, seg.frontmostApp != app { return false }
            if let h = selectedHour {
                let cal = Calendar.current
                guard let dayStart = DaySummaryBuilder.dateFromString(selectedDate, calendar: cal),
                      let hStart = cal.date(byAdding: .hour, value: h, to: dayStart),
                      let hEnd = cal.date(byAdding: .hour, value: 1, to: hStart) else { return false }
                return seg.end > hStart && seg.start < hEnd
            }
            return true
        }
    }

    private func reload() {
        let live = model.liveTodaySnapshot
        if mode == .day {
            if selectedDate == live.date { daySegments = live.segments; dayEvents = live.events }
            else { let day = model.store.loadDay(dateString: selectedDate); daySegments = day.segments; dayEvents = day.events }
            daySummary = DaySummaryBuilder.build(date: selectedDate, segments: daySegments, events: dayEvents)
            hourlyBuckets = DaySummaryBuilder.hourlyBreakdown(segments: daySegments)
        } else {
            rangeSummary = DaySummaryBuilder.buildRange(dates: DaySummaryBuilder.recentDates(days: mode == .week ? 7 : 30), store: model.store, liveToday: live)
        }
    }

    private func shiftDay(_ delta: Int) {
        guard let cur = DaySummaryBuilder.dateFromString(selectedDate), let next = Calendar.current.date(byAdding: .day, value: delta, to: cur) else { return }
        let str = TimelineStore.dateString(for: next)
        if str <= today { selectedDate = str }
    }

    private func railButton(_ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.muted).frame(width: 22, height: 22).contentShape(Rectangle()) }.buttonStyle(.plain)
    }
    private func kpiCell(_ label: String, _ value: String, accent: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.system(size: 10)).foregroundStyle(Theme.faint)
            Text(value).font(.system(size: 13, weight: .medium)).monospacedDigit().foregroundStyle(accent ? Theme.accent : Theme.ink)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private func sectionLabel(_ title: String) -> some View {
        Text(title).font(.system(size: 10, weight: .semibold)).tracking(0.6).foregroundStyle(Theme.faint)
    }
    private var hairline: some View { Rectangle().fill(Theme.border).frame(height: 1) }
}
