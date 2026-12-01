import WidgetKit
import SwiftUI
import ActivityKit
import AlarmKit

struct OmniAlarmTimelineEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetAlarmSnapshot
}

struct OmniAlarmTimelineProvider: TimelineProvider {
    func placeholder(in context: Context) -> OmniAlarmTimelineEntry {
        OmniAlarmTimelineEntry(date: Date(), snapshot: .placeholder)
    }

    func getSnapshot(in context: Context, completion: @escaping (OmniAlarmTimelineEntry) -> Void) {
        completion(OmniAlarmTimelineEntry(date: Date(), snapshot: SharedWidgetBridge.loadSnapshot()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<OmniAlarmTimelineEntry>) -> Void) {
        let now = Date()
        let snap = SharedWidgetBridge.loadSnapshot()
        let entry = OmniAlarmTimelineEntry(date: now, snapshot: snap)
        let refreshDate = Calendar.current.date(byAdding: .minute, value: 15, to: now) ?? now.addingTimeInterval(900)
        completion(Timeline(entries: [entry], policy: .after(refreshDate)))
    }
}

struct OmniNextAlarmWidgetView: View {
    @Environment(\.widgetFamily) private var family
    var entry: OmniAlarmTimelineEntry

    var body: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 1) {
                    Image(systemName: "alarm.fill")
                        .font(.system(size: 11, weight: .bold))
                    Text(entry.snapshot.nextAlarmTimeText ?? "--:--")
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .monospacedDigit()
                }
            }

        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Image(systemName: "alarm.fill")
                        .font(.caption2)
                    Text(entry.snapshot.nextAlarmTitle ?? "暂无待响闹钟")
                        .font(.caption.bold())
                        .lineLimit(1)
                }
                Text(entry.snapshot.nextAlarmTimeText ?? "--:--")
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                    .monospacedDigit()
                Text(entry.snapshot.nextAlarmReason ?? entry.snapshot.todayLunarText)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

        case .accessoryInline:
            Text("下次闹钟 \(entry.snapshot.nextAlarmTimeText ?? "无") · \(entry.snapshot.nextAlarmReason ?? entry.snapshot.todayLunarText)")

        case .systemMedium:
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 5) {
                        Image(systemName: "alarm.waves.left.and.right.fill")
                            .foregroundStyle(.orange)
                        Text("全能闹钟")
                            .font(.caption.bold())
                            .foregroundStyle(.secondary)
                    }
                    Text(entry.snapshot.nextAlarmTimeText ?? "暂无闹钟")
                        .font(.system(size: 32, weight: .bold, design: .rounded))
                        .monospacedDigit()
                    Text(entry.snapshot.nextAlarmTitle ?? "点击打开添加排班或节假日闹钟")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 6) {
                    if let badge = entry.snapshot.todayBadgeText {
                        Text("今日 · \(badge)")
                            .font(.caption2.bold())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(Color.blue))
                    }
                    Text(entry.snapshot.todayLunarText)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text("\(entry.snapshot.activeAlarmCount) 个守护中")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.blue)
                }
            }
            .padding(4)

        default:
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: "alarm.fill")
                        .foregroundStyle(.blue)
                    Spacer()
                    if let badge = entry.snapshot.todayBadgeText {
                        Text(badge)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.blue))
                    }
                }
                Spacer()
                Text(entry.snapshot.nextAlarmTimeText ?? "--:--")
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .monospacedDigit()
                Text(entry.snapshot.nextAlarmReason ?? entry.snapshot.todayLunarText)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
}

struct OmniNextAlarmWidget: Widget {
    let kind: String = "OmniNextAlarmWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: OmniAlarmTimelineProvider()) { entry in
            OmniNextAlarmWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("最近闹钟与排班")
        .description("在锁屏或桌面随时查看下一次响铃时间与今日轮班/调休状态。")
        .supportedFamilies([
            .systemSmall,
            .systemMedium,
            .accessoryCircular,
            .accessoryRectangular,
            .accessoryInline
        ])
    }
}

/// iOS 26 AlarmKit 锁屏与灵动岛实时活动配置
struct OmniAlarmLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: AlarmAttributes<OmniAlarmMetadata>.self) { context in
            // 锁屏实时活动横幅
            HStack(spacing: 12) {
                Image(systemName: "alarm.waves.left.and.right.fill")
                    .font(.title2)
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 3) {
                    Text(context.attributes.metadata?.title ?? "全能闹钟")
                        .font(.headline)
                    Text(modeDescription(for: context.state.mode))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text(context.attributes.metadata?.alarmTypeRaw ?? "静音穿透")
                    .font(.caption2.bold())
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.blue.opacity(0.15)))
                    .foregroundStyle(.blue)
            }
            .padding(14)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(context.attributes.metadata?.alarmTypeRaw ?? "闹钟", systemImage: "alarm.fill")
                        .font(.caption.bold())
                        .foregroundStyle(.orange)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(modeShortBadge(for: context.state.mode))
                        .font(.caption.bold())
                        .foregroundStyle(.blue)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Text(context.attributes.metadata?.title ?? "全能闹钟守护中")
                        .font(.subheadline.weight(.semibold))
                }
            } compactLeading: {
                Image(systemName: "alarm.fill")
                    .foregroundStyle(.orange)
            } compactTrailing: {
                Text(modeShortBadge(for: context.state.mode))
                    .font(.caption2.bold())
            } minimal: {
                Image(systemName: "alarm.fill")
                    .foregroundStyle(.orange)
            }
        }
    }

    private func modeDescription(for mode: AlarmPresentationState.Mode) -> String {
        switch mode {
        case .alert(let alert):
            return String(format: "%02d:%02d 准点响铃中", alert.time.hour, alert.time.minute)
        case .countdown:
            return "贪睡 / 倒计时运行中"
        case .paused:
            return "倒计时已暂停"
        @unknown default:
            return "系统闹铃已就绪"
        }
    }

    private func modeShortBadge(for mode: AlarmPresentationState.Mode) -> String {
        switch mode {
        case .alert(let alert):
            return String(format: "%02d:%02d", alert.time.hour, alert.time.minute)
        case .countdown:
            return "倒计时"
        case .paused:
            return "暂停"
        @unknown default:
            return "就绪"
        }
    }
}

@main
struct OmniAlarmWidgetBundle: WidgetBundle {
    var body: some Widget {
        OmniNextAlarmWidget()
        OmniAlarmLiveActivityWidget()
    }
}
