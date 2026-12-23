// Adaptive dark/light SwiftUI tokens mirroring Tearoom's 95% neutral / 5% micro-accent palette.
// Sole source of raw color and spacing constants for ExteroApp (see DESIGN.md).

import AppKit
import ExteroCore
import SwiftUI

enum Theme {
    private static func adaptive(dark: UInt32, darkAlpha: CGFloat = 1, light: UInt32, lightAlpha: CGFloat = 1) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let hex = isDark ? dark : light
            let alpha = isDark ? darkAlpha : lightAlpha
            let r = CGFloat((hex >> 16) & 0xFF) / 255.0
            let g = CGFloat((hex >> 8) & 0xFF) / 255.0
            let b = CGFloat(hex & 0xFF) / 255.0
            return NSColor(srgbRed: r, green: g, blue: b, alpha: alpha)
        })
    }

    static let bg = adaptive(dark: 0x191919, light: 0xFFFFFF)
    static let railBg = adaptive(dark: 0x141414, light: 0xF7F7F7)
    static let surface = adaptive(dark: 0x242424, light: 0xFFFFFF)
    static let surfaceSubtle = adaptive(dark: 0x2C2C2C, light: 0xF0F0F0)
    static let awayBar = adaptive(dark: 0x3D3D3D, light: 0xD4D4D4)
    static let border = adaptive(dark: 0xFFFFFF, darkAlpha: 0.08, light: 0x000000, lightAlpha: 0.08)
    static let ink = adaptive(dark: 0xEBEBEB, light: 0x262626)
    static let muted = adaptive(dark: 0x9B9B9B, light: 0x6B6B6B)
    static let faint = adaptive(dark: 0x6F6F6F, light: 0x919191)
    static let accent = adaptive(dark: 0x78A860, light: 0x4D7C3D)
    static let warn = adaptive(dark: 0xE2A93B, light: 0xB4690E)
    static let warnBg = adaptive(dark: 0xE2A93B, darkAlpha: 0.11, light: 0xB4690E, lightAlpha: 0.09)

    static let width: CGFloat = 320
    static let padH: CGFloat = 16
    static let padV: CGFloat = 12
    static let radiusSm: CGFloat = 6
    static let radiusMd: CGFloat = 8
}

@MainActor
extension Theme {
    static var hairline: some View {
        Rectangle().fill(border).frame(height: 1)
    }

    static func sectionLabel(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 10, weight: .semibold))
            .tracking(0.6)
            .foregroundStyle(faint)
    }

    static func metricCell(_ label: String, _ value: String, accent: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.system(size: 10)).foregroundStyle(faint)
            Text(value)
                .font(.system(size: 13, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(accent ? Theme.accent : ink)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    static func appBarRow(name: String, seconds: Double, peak: Double, nameWidth: CGFloat, valueWidth: CGFloat, selected: Bool = false) -> some View {
        HStack(spacing: 8) {
            Text(name)
                .font(.system(size: 11, weight: selected ? .semibold : .regular))
                .foregroundStyle(ink)
                .lineLimit(1)
                .frame(width: nameWidth, alignment: .leading)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(surfaceSubtle).frame(height: 3)
                    Capsule()
                        .fill(selected ? accent : ink)
                        .frame(width: max(2, geo.size.width * CGFloat(seconds / peak)), height: 3)
                }
                .frame(maxHeight: .infinity)
            }
            .frame(height: 12)
            Text(DisplayFormatting.formatCompact(seconds))
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(muted)
                .frame(width: valueWidth, alignment: .trailing)
        }
    }

    static func stackedBar(active: Double, idle: Double, away: Double, peak: Double, highlighted: Bool) -> some View {
        let h: CGFloat = 84
        return VStack(spacing: 0) {
            Spacer(minLength: 0)
            if away > 0 { Rectangle().fill(awayBar).frame(height: max(1, h * CGFloat(away / peak))) }
            if idle > 0 { Rectangle().fill(muted).frame(height: max(1, h * CGFloat(idle / peak))) }
            if active > 0 { Rectangle().fill(accent).frame(height: max(1, h * CGFloat(active / peak))) }
        }
        .frame(maxWidth: .infinity)
        .frame(height: h)
        .background(highlighted ? surfaceSubtle : surface.opacity(0.35), in: RoundedRectangle(cornerRadius: 2))
        .overlay(RoundedRectangle(cornerRadius: 2).stroke(highlighted ? ink.opacity(0.45) : .clear, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 2))
    }

    static func legendDot(_ color: Color, _ label: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(label).font(.system(size: 10)).foregroundStyle(faint)
        }
    }

    static func emptyText(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(faint)
            .frame(maxHeight: .infinity, alignment: .topLeading)
            .padding(.top, 8)
    }

    static func railButton(_ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(muted)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    static func eventRow(_ evt: StateEvent) -> some View {
        HStack(spacing: 8) {
            Text(DisplayFormatting.formatClock(evt.timestamp))
                .font(.system(size: 11, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(faint)
            Text(DisplayFormatting.eventLabel(evt.kind))
                .font(.system(size: 11))
                .foregroundStyle(ink)
            Spacer()
            if let detail = DisplayFormatting.formatEventDetail(evt.detail) {
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(muted)
                    .lineLimit(1)
            }
        }
    }

    static func segmentRow(_ seg: TimelineSegment) -> some View {
        let appLabel = (seg.presence == .away || seg.presence == .carrying) ? "—" : (seg.frontmostApp ?? "—")
        return HStack(spacing: 8) {
            Text("\(DisplayFormatting.formatClock(seg.start))–\(DisplayFormatting.formatClock(seg.end))")
                .font(.system(size: 11, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(faint)
                .frame(width: 82, alignment: .leading)
            Text(DisplayFormatting.presenceLabel(seg.presence))
                .font(.system(size: 11))
                .foregroundStyle(seg.presence == .active ? accent : muted)
                .frame(width: 30, alignment: .leading)
            Text(appLabel)
                .font(.system(size: 11))
                .foregroundStyle(ink)
                .lineLimit(1)
            if let cue = DisplayFormatting.audioCue(mode: seg.audioMode, micClients: seg.micClients, outputClients: []) {
                Text(cue).font(.system(size: 10)).foregroundStyle(muted).lineLimit(1)
            }
            Spacer()
            Text(DisplayFormatting.formatDuration(seg.durationSeconds))
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(muted)
        }
        .padding(.vertical, 3)
    }

    static func rangeDayRow(_ d: DaySummary) -> some View {
        HStack {
            Text(d.date)
                .font(.system(size: 11, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(ink)
            Spacer()
            Text("活跃 \(DisplayFormatting.formatCompact(d.activeSeconds))")
                .font(.system(size: 11)).monospacedDigit().foregroundStyle(accent)
            Text("通话 \(DisplayFormatting.formatCompact(d.duplexAudioSeconds))")
                .font(.system(size: 11)).monospacedDigit().foregroundStyle(muted)
                .frame(width: 68, alignment: .trailing)
            Text("离开 \(DisplayFormatting.formatCompact(d.awaySeconds))")
                .font(.system(size: 11)).monospacedDigit().foregroundStyle(faint)
                .frame(width: 68, alignment: .trailing)
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 6)
        .contentShape(Rectangle())
    }
}
