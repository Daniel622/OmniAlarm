import SwiftUI

struct ReminderHubView: View {
    @Bindable var store: AlarmStore
    @State private var customMinutes: Int = 10
    @State private var customTitle: String = "临时提醒"

    private var upcomingWeekOccurrences: [(alarm: AlarmItem, occurrence: ScheduledOccurrence)] {
        let now = Date()
        let sevenDaysLater = Calendar.current.date(byAdding: .day, value: 7, to: now) ?? now
        var pairs: [(AlarmItem, ScheduledOccurrence)] = []
        for alarm in store.alarms where alarm.isEnabled && !alarm.isPaused {
            let list = AlarmScheduleCalculator.nextOccurrences(
                for: alarm,
                from: now,
                count: 6,
                overrides: store.dayOverrides
            )
            for occ in list where occ.fireDate <= sevenDaysLater {
                pairs.append((alarm, occ))
            }
        }
        return pairs.sorted { $0.1.fireDate < $1.1.fireDate }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("快捷倒计时与响铃日程")
                            .font(.system(size: 26, weight: .bold))
                        Text("基于 iOS 26 AlarmKit 倒计时接口，静音模式依然准时响铃提醒")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    quickTimersGrid
                    customTimerCard
                    ringtoneQuickPreviewCard
                    upcomingTimelineSection
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 135)
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationBarHidden(true)
        }
    }

    private var quickTimersGrid: some View {
        let cols = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
        return LazyVGrid(columns: cols, spacing: 12) {
            ForEach(store.quickTimers) { timer in
                Button {
                    store.toggleQuickTimer(timer)
                } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Image(systemName: timer.icon)
                                .font(.title3)
                                .foregroundStyle(timer.isRunning ? .white : .blue)
                            Spacer()
                            Text(timer.isRunning ? "运行中" : "\(timer.durationMinutes) 分钟")
                                .font(.caption2.bold())
                                .foregroundStyle(timer.isRunning ? .white : .secondary)
                        }
                        Text(timer.title)
                            .font(.headline)
                            .foregroundStyle(timer.isRunning ? .white : .primary)
                        if let fireDate = timer.fireDate, timer.isRunning {
                            Text("预计 \(timeFormatter.string(from: fireDate)) 响铃")
                                .font(.caption2)
                                .foregroundStyle(.white.opacity(0.9))
                        } else {
                            Text("点击启动静音穿透倒计时")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(timer.isRunning ? Color.blue : Color(.secondarySystemGroupedBackground))
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var customTimerCard: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("自定义快速倒计时")
                    .font(.subheadline.bold())
                Stepper("时长：\(customMinutes) 分钟", value: $customMinutes, in: 1...180, step: 5)
                    .font(.caption)
            }
            Spacer()
            Button {
                store.startCustomQuickAlarm(title: customTitle, minutes: customMinutes)
            } label: {
                Text("立即启动")
                    .font(.caption.bold())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(Capsule().fill(Color.orange))
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private var ringtoneQuickPreviewCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("内置闹铃音效试听", systemImage: "music.quarternote.3")
                    .font(.subheadline.bold())
                    .foregroundStyle(.blue)
                Spacer()
                Button("停止试听") {
                    AlarmKitEngine.shared.stopAudioPreview()
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(AlarmItem.previewableBuiltInSounds, id: \.self) { sound in
                        Button {
                            AlarmKitEngine.shared.previewSoundFile(sound)
                            store.showToast("正在试听：\(sound)")
                        } label: {
                            Label(sound.replacingOccurrences(of: ".caf", with: ""), systemImage: "play.circle.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.blue)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(Capsule().fill(Color.blue.opacity(0.12)))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private var upcomingTimelineSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("未来 7 天响铃时间轴 (\(upcomingWeekOccurrences.count) 次)")
                .font(.subheadline.bold())

            if upcomingWeekOccurrences.isEmpty {
                Text("未来 7 天内暂无排定闹钟")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 16)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(upcomingWeekOccurrences.prefix(10).enumerated()), id: \.element.occurrence.id) { idx, entry in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(dayTimeFormatter.string(from: entry.occurrence.fireDate))
                                    .font(.subheadline.weight(.semibold).monospacedDigit())
                                Text("\(entry.alarm.displayTitle) · \(entry.occurrence.reason) · \(entry.alarm.soundName)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(entry.alarm.useAlarmKit ? "AlarmKit" : "强力响铃")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(entry.alarm.useAlarmKit ? .orange : .purple)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(
                                    Capsule().fill((entry.alarm.useAlarmKit ? Color.orange : Color.purple).opacity(0.12))
                                )
                        }
                        .padding(.vertical, 10)
                        .padding(.horizontal, 14)

                        if idx < min(upcomingWeekOccurrences.count, 10) - 1 {
                            Divider().padding(.leading, 14)
                        }
                    }
                }
                .background(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(Color(.secondarySystemGroupedBackground))
                )
            }
        }
    }

    private var timeFormatter: DateFormatter {
        let df = DateFormatter()
        df.dateFormat = "HH:mm"
        return df
    }

    private var dayTimeFormatter: DateFormatter {
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_CN")
        df.dateFormat = "MM月dd日 (EEE) HH:mm"
        return df
    }
}
