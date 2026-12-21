import ActivityKit
import WidgetKit
import SwiftUI

/// The focus timer on the Lock Screen and in the Dynamic Island.
struct TimerLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TimerAttributes.self) { ctx in
            LockScreenTimer(attr: ctx.attributes, s: ctx.state)
                .activityBackgroundTint(Color(hex: ctx.attributes.bg, fallback: .black).opacity(0.92))
                .activitySystemActionForegroundColor(Color(hex: ctx.attributes.accent, fallback: .orange))
                .widgetURL(URL(string: "notesapp://timer"))
        } dynamicIsland: { ctx in
            let ac = Color(hex: ctx.attributes.accent, fallback: .orange)
            let s = ctx.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 6) {
                        Ring(s: s, accent: ac).frame(width: 22, height: 22)
                        Text(s.segs > 1 ? "\(s.seg) of \(s.segs)" : "Focus")
                            .font(.system(size: 14, weight: .semibold)).foregroundStyle(ac)
                    }
                    .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Countdown(s: s)
                        .font(.system(size: 30, weight: .light, design: .rounded))
                        .foregroundStyle(.white)
                        .frame(maxWidth: 110, alignment: .trailing)
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(s.title.isEmpty ? "Focus timer" : s.title)
                                .font(.system(size: 15, weight: .medium)).foregroundStyle(.white).lineLimit(1)
                            Spacer()
                            if s.paused { Text("Paused").font(.system(size: 13)).foregroundStyle(.secondary) }
                            else if !s.next.isEmpty { Text("Next: \(s.next)").font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1) }
                        }
                        Bar(s: s, accent: ac)
                    }
                    .padding(.horizontal, 4)
                }
            } compactLeading: {
                Ring(s: s, accent: ac).frame(width: 18, height: 18).padding(.leading, 2)
            } compactTrailing: {
                Countdown(s: s)
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(ac)
                    .frame(maxWidth: 46, alignment: .trailing)
            } minimal: {
                Ring(s: s, accent: ac).frame(width: 18, height: 18)
            }
            .widgetURL(URL(string: "notesapp://timer"))
            .keylineTint(ac)
        }
    }
}

private func clock(_ secs: Double) -> String {
    let s = Int(secs.rounded(.up)), h = s / 3600, m = s % 3600 / 60, x = s % 60
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, x) : String(format: "%d:%02d", m, x)
}

/// Counts down live while running; shows the time left while paused
struct Countdown: View {
    let s: TimerAttributes.ContentState
    var body: some View {
        Group {
            if s.finished { Text("Done") }
            else if s.paused { Text(clock(s.remaining)) }
            else { Text(timerInterval: s.start...max(s.start, s.end), countsDown: true) }
        }
        .monospacedDigit()
        .multilineTextAlignment(.trailing)
    }
}

struct Ring: View {
    let s: TimerAttributes.ContentState
    let accent: Color
    var body: some View {
        Group {
            if s.paused || s.finished {
                ProgressView(value: s.finished ? 0 : max(0, min(1, s.remaining / s.total)))
            } else {
                ProgressView(timerInterval: s.start...max(s.start, s.end), countsDown: true,
                             label: { EmptyView() }, currentValueLabel: { EmptyView() })
            }
        }
        .progressViewStyle(.circular)
        .tint(accent)
    }
}

struct Bar: View {
    let s: TimerAttributes.ContentState
    let accent: Color
    var body: some View {
        Group {
            if s.paused || s.finished {
                ProgressView(value: s.finished ? 1 : max(0, min(1, 1 - s.remaining / s.total)))
            } else {
                ProgressView(timerInterval: s.start...max(s.start, s.end), countsDown: false,
                             label: { EmptyView() }, currentValueLabel: { EmptyView() })
            }
        }
        .progressViewStyle(.linear)
        .tint(accent)
    }
}

struct LockScreenTimer: View {
    let attr: TimerAttributes
    let s: TimerAttributes.ContentState

    var body: some View {
        let ac = Color(hex: attr.accent, fallback: .orange)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        Image(systemName: "hourglass")
                        Text(s.finished ? "Session complete" : s.paused ? "Paused" : s.segs > 1 ? "Task \(s.seg) of \(s.segs)" : "Focus")
                    }
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(ac)
                    Text(s.title.isEmpty ? "Focus timer" : s.title)
                        .font(.system(size: 17, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                    if !s.next.isEmpty && !s.finished {
                        Text("Next: \(s.next)").font(.system(size: 13)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                Countdown(s: s)
                    .font(.system(size: 42, weight: .light, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(maxWidth: 150, alignment: .trailing)
            }
            Bar(s: s, accent: ac)
        }
        .padding(16)
    }
}
