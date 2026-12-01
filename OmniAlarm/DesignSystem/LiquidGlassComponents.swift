import SwiftUI

enum AppTab: String, CaseIterable, Identifiable {
    case home = "首页"
    case schedule = "日程"
    case reminder = "提醒"
    case profile = "我的"

    var id: String { rawValue }

    var symbolName: String {
        switch self {
        case .home: return "house"
        case .schedule: return "calendar"
        case .reminder: return "bell"
        case .profile: return "face.smiling"
        }
    }

    var activeSymbolName: String {
        switch self {
        case .home: return "house.fill"
        case .schedule: return "calendar.circle.fill"
        case .reminder: return "bell.fill"
        case .profile: return "face.smiling.inverse"
        }
    }
}

/// 1:1 OK闹钟风格「否 / 是」胶囊分段开关
struct YesNoPillToggle: View {
    @Binding var isOn: Bool

    var body: some View {
        HStack(spacing: 2) {
            Button {
                withAnimation(.snappy(duration: 0.2)) { isOn = false }
            } label: {
                Text("否")
                    .font(.system(size: 13, weight: !isOn ? .semibold : .regular))
                    .foregroundStyle(!isOn ? Color.primary : Color.secondary)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 5)
                    .background {
                        if !isOn {
                            Capsule()
                                .fill(Color(.systemBackground))
                                .shadow(color: .black.opacity(0.08), radius: 2, y: 1)
                        }
                    }
            }
            .buttonStyle(.plain)

            Button {
                withAnimation(.snappy(duration: 0.2)) { isOn = true }
            } label: {
                Text("是")
                    .font(.system(size: 13, weight: isOn ? .semibold : .regular))
                    .foregroundStyle(isOn ? Color.primary : Color.secondary)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 5)
                    .background {
                        if isOn {
                            Capsule()
                                .fill(Color(.systemBackground))
                                .shadow(color: .black.opacity(0.08), radius: 2, y: 1)
                        }
                    }
            }
            .buttonStyle(.plain)
        }
        .padding(3)
        .background(Capsule().fill(Color(.systemGray5)))
    }
}

/// 通用双项胶囊切换器（如 周日/周一、编辑时间/响铃时间、滚动/日历）
struct DualOptionPillSwitch: View {
    let leftTitle: String
    let rightTitle: String
    @Binding var selectRight: Bool

    var body: some View {
        HStack(spacing: 2) {
            Button {
                withAnimation(.snappy(duration: 0.2)) { selectRight = false }
            } label: {
                Text(leftTitle)
                    .font(.system(size: 13, weight: !selectRight ? .semibold : .regular))
                    .foregroundStyle(!selectRight ? Color.primary : Color.secondary)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                    .background {
                        if !selectRight {
                            Capsule()
                                .fill(Color(.systemBackground))
                                .shadow(color: .black.opacity(0.08), radius: 2, y: 1)
                        }
                    }
            }
            .buttonStyle(.plain)

            Button {
                withAnimation(.snappy(duration: 0.2)) { selectRight = true }
            } label: {
                Text(rightTitle)
                    .font(.system(size: 13, weight: selectRight ? .semibold : .regular))
                    .foregroundStyle(selectRight ? Color.primary : Color.secondary)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                    .background {
                        if selectRight {
                            Capsule()
                                .fill(Color(.systemBackground))
                                .shadow(color: .black.opacity(0.08), radius: 2, y: 1)
                        }
                    }
            }
            .buttonStyle(.plain)
        }
        .padding(3)
        .background(Capsule().fill(Color(.systemGray5)))
    }
}

/// 底部悬浮 `+` 按钮 + 液态玻璃胶囊四栏导航栏
struct LiquidGlassTabBar: View {
    @Binding var selectedTab: AppTab
    var onAddTapped: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            Button(action: onAddTapped) {
                Image(systemName: "plus")
                    .font(.system(size: 24, weight: .regular))
                    .foregroundStyle(.white)
                    .frame(width: 50, height: 50)
                    .background(
                        Circle()
                            .fill(
                                LinearGradient(
                                    colors: [Color(red: 0.24, green: 0.52, blue: 0.96), Color(red: 0.16, green: 0.42, blue: 0.90)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .shadow(color: Color.blue.opacity(0.35), radius: 8, y: 4)
                    )
            }
            .buttonStyle(.plain)

            HStack(spacing: 4) {
                ForEach(AppTab.allCases) { tab in
                    let isSelected = (selectedTab == tab)
                    Button {
                        withAnimation(.snappy(duration: 0.22)) {
                            selectedTab = tab
                        }
                    } label: {
                        VStack(spacing: 3) {
                            Image(systemName: isSelected ? tab.activeSymbolName : tab.symbolName)
                                .font(.system(size: 18, weight: isSelected ? .semibold : .regular))
                            Text(tab.rawValue)
                                .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                        }
                        .foregroundStyle(isSelected ? Color.blue : Color.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background {
                            if isSelected {
                                Capsule()
                                    .fill(Color(.systemGray5).opacity(0.9))
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(5)
            .background(
                Capsule()
                    .fill(.ultraThinMaterial)
                    .overlay(
                        Capsule()
                            .stroke(Color.white.opacity(0.65), lineWidth: 0.8)
                    )
                    .shadow(color: .black.opacity(0.09), radius: 14, y: 5)
            )
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 4)
    }
}

/// 轮班闹钟日方格组件（第 N 天 / 7:30 或 不响铃）
struct ShiftSlotCardView: View {
    let slot: ShiftDaySlot
    var onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            VStack(spacing: 0) {
                Text("第 \(slot.dayIndex) 天")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(
                        slot.isRinging
                        ? Color(red: 0.25, green: 0.49, blue: 0.92)
                        : Color(red: 0.36, green: 0.56, blue: 0.88).opacity(0.85)
                    )

                Text(slot.timeText)
                    .font(.system(size: 15, weight: slot.isRinging ? .semibold : .regular))
                    .foregroundStyle(slot.isRinging ? Color.primary : Color.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(Color(.secondarySystemGroupedBackground))
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(Color.blue.opacity(slot.isRinging ? 0.45 : 0.22), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
}

/// 顶部实时试听 / 响铃模拟横幅
struct ActiveRingingOverlayBanner: View {
    let alarm: AlarmItem
    var onSnooze: () -> Void
    var onStopAndOpen: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "bell.and.waves.left.and.right.fill")
                    .foregroundStyle(.orange)
                    .font(.title3)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(alarm.primaryTimeString) · \(alarm.displayTitle)")
                        .font(.subheadline.bold())
                        .foregroundStyle(.white)
                    Text(alarm.useAlarmKit ? "iOS 26 静音穿透响铃中 · \(alarm.soundName)" : "强力铃声提醒中 · \(alarm.soundName)")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.8))
                }
                Spacer()
            }

            HStack(spacing: 10) {
                if alarm.snoozeMinutes > 0 {
                    Button(action: onSnooze) {
                        Label("稍后(\(alarm.snoozeMinutes)分)", systemImage: "zzz")
                            .font(.caption.bold())
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(Capsule().fill(Color.white.opacity(0.2)))
                    }
                }
                Button(action: onStopAndOpen) {
                    Label(
                        alarm.launchApp == .none ? "关闭响铃" : "关闭并打开\(alarm.launchApp.rawValue)",
                        systemImage: "stop.circle.fill"
                    )
                    .font(.caption.bold())
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(Color.orange))
                }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Color.black.opacity(0.88))
                .shadow(color: .black.opacity(0.25), radius: 12, y: 6)
        )
        .padding(.horizontal, 16)
    }
}
