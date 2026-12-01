import SwiftUI

struct HomeView: View {
    @Bindable var store: AlarmStore
    var onEditAlarm: (AlarmItem) -> Void
    var onAddQuick: () -> Void

    @State private var searchText: String = ""
    @State private var showingSearchBar: Bool = false
    @State private var pendingDeleteAlarm: AlarmItem? = nil
    @State private var showingClearDisabledAlert: Bool = false

    private let headerClockFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_CN")
        df.dateFormat = "M-d EEE HH:mm:ss"
        return df
    }()

    private let shortDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        return df
    }()

    private var filteredAlarms: [AlarmItem] {
        let keyword = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { return store.displayedAlarms }
        return store.displayedAlarms.filter {
            $0.displayTitle.localizedCaseInsensitiveContains(keyword) ||
            $0.primaryTimeString.contains(keyword) ||
            $0.type.rawValue.contains(keyword)
        }
    }

    /// 启用中且 365 天内触发的闹钟
    private var activeWithinYearAlarms: [(alarm: AlarmItem, nextOcc: ScheduledOccurrence?)] {
        let now = Date()
        let oneYearLater = Calendar.current.date(byAdding: .year, value: 1, to: now) ?? now.addingTimeInterval(365 * 86400)
        var list: [(AlarmItem, ScheduledOccurrence?)] = []
        for alarm in filteredAlarms where alarm.isEnabled {
            let occ = AlarmScheduleCalculator.nextOccurrences(for: alarm, from: now, count: 1, overrides: store.dayOverrides).first
            if let fire = occ?.fireDate, fire > oneYearLater {
                continue
            }
            list.append((alarm, occ))
        }
        return list
    }

    /// 启用中且超过 1 年后触发的远期闹钟（对齐原版「一年后」分组）
    private var activeBeyondYearAlarms: [(alarm: AlarmItem, nextOcc: ScheduledOccurrence?)] {
        let now = Date()
        let oneYearLater = Calendar.current.date(byAdding: .year, value: 1, to: now) ?? now.addingTimeInterval(365 * 86400)
        var list: [(AlarmItem, ScheduledOccurrence?)] = []
        for alarm in filteredAlarms where alarm.isEnabled {
            let occ = AlarmScheduleCalculator.nextOccurrences(for: alarm, from: now, count: 1, overrides: store.dayOverrides).first
            if let fire = occ?.fireDate, fire > oneYearLater {
                list.append((alarm, occ))
            }
        }
        return list
    }

    /// 已关闭的闹钟自动变灰沉底至「已关闭」分组
    private var disabledAlarms: [AlarmItem] {
        filteredAlarms.filter { !$0.isEnabled }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                topGreetingAndClockBar

                if showingSearchBar {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(.secondary)
                        TextField("搜索闹钟名称、时间或类型...", text: $searchText)
                            .font(.subheadline)
                        if !searchText.isEmpty {
                            Button {
                                searchText = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(.secondarySystemGroupedBackground)))
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
                }

                if filteredAlarms.isEmpty {
                    emptyPlaceholder
                } else {
                    List {
                        // 顶部最近响铃卡片（仅在有待响闹钟时展示）
                        if let upcoming = store.nextUpcomingAlarmPair, searchText.isEmpty {
                            Section {
                                heroCountdownCard(upcoming: upcoming)
                                    .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 8, trailing: 16))
                                    .listRowSeparator(.hidden)
                                    .listRowBackground(Color.clear)
                            }
                        }

                        // 分组 1：一年内启用闹钟
                        if !activeWithinYearAlarms.isEmpty {
                            Section {
                                ForEach(activeWithinYearAlarms, id: \.alarm.id) { item in
                                    enabledAlarmRow(alarm: item.alarm, nextOcc: item.nextOcc)
                                }
                            } header: {
                                Text("一年内")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .textCase(nil)
                            }
                        }

                        // 分组 2：一年后远期闹钟
                        if !activeBeyondYearAlarms.isEmpty {
                            Section {
                                ForEach(activeBeyondYearAlarms, id: \.alarm.id) { item in
                                    enabledAlarmRow(alarm: item.alarm, nextOcc: item.nextOcc)
                                }
                            } header: {
                                Text("一年后")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .textCase(nil)
                            }
                        }

                        // 分组 3：已关闭闹钟（自动变灰置于底部 + 一键清空图标）
                        if !disabledAlarms.isEmpty {
                            Section {
                                ForEach(disabledAlarms) { alarm in
                                    disabledAlarmRow(alarm: alarm)
                                }
                            } header: {
                                HStack {
                                    Text("已关闭")
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    Button {
                                        showingClearDisabledAlert = true
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.subheadline)
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                }
                                .textCase(nil)
                            }
                        }

                        // 底部安全留白，避开悬浮 `+` 与液态玻璃导航栏
                        Section {
                            Color.clear
                                .frame(height: 115)
                                .listRowSeparator(.hidden)
                                .listRowBackground(Color.clear)
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .background(Color(.systemGroupedBackground))
                }
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationBarHidden(true)
            // 1:1 原版删除确认框：「确定删除 23:10?」 -> 取消 | 确认
            .alert(
                pendingDeleteAlarm.map { "确定删除 \($0.primaryTimeString)?" } ?? "确定删除?",
                isPresented: Binding(
                    get: { pendingDeleteAlarm != nil },
                    set: { if !$0 { pendingDeleteAlarm = nil } }
                )
            ) {
                Button("取消", role: .cancel) {
                    pendingDeleteAlarm = nil
                }
                Button("确认", role: .destructive) {
                    if let target = pendingDeleteAlarm {
                        withAnimation {
                            store.deleteAlarm(id: target.id)
                        }
                    }
                    pendingDeleteAlarm = nil
                }
            }
            .alert("确定清空全部已关闭的闹钟?", isPresented: $showingClearDisabledAlert) {
                Button("取消", role: .cancel) {}
                Button("确认", role: .destructive) {
                    withAnimation {
                        store.deleteAllDisabledAlarms()
                    }
                }
            } message: {
                Text("将永久删除「已关闭」列表中的 \(disabledAlarms.count) 个闹钟。")
            }
        }
    }

    // MARK: - Top Live Clock & Search Header (对齐原版顶部样式)

    private var topGreetingAndClockBar: some View {
        HStack(alignment: .center) {
            TimelineView(.periodic(from: .now, by: 1.0)) { context in
                Text(headerClockFormatter.string(from: context.date))
                    .font(.subheadline.weight(.medium).monospacedDigit())
                    .foregroundStyle(.primary.opacity(0.85))
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 2) {
                Button {
                    withAnimation(.snappy(duration: 0.2)) {
                        showingSearchBar.toggle()
                        if !showingSearchBar { searchText = "" }
                    }
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(.primary)
                }
                .buttonStyle(.plain)

                Text(greetingText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 8)
        .padding(.bottom, 6)
    }

    private var greetingText: String {
        let h = Calendar.current.component(.hour, from: Date())
        if h < 6 { return "夜深了!" }
        if h < 12 { return "早上好!" }
        if h < 18 { return "下午好!" }
        return "您好!"
    }

    // MARK: - Hero Countdown Card

    private func heroCountdownCard(upcoming: (alarm: AlarmItem, fireDate: Date, reason: String)) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(upcoming.alarm.displayTitle, systemImage: upcoming.alarm.type.iconName)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineLimit(1)
                Spacer()
                Text(upcoming.alarm.useAlarmKit ? "静音强震穿透" : "强力提醒")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.white.opacity(0.22)))
            }

            TimelineView(.periodic(from: .now, by: 1.0)) { context in
                let remain = Int(upcoming.fireDate.timeIntervalSince(context.date))
                if remain > 0 && remain <= 3600 {
                    Text(String(format: "%02d:%02d 后响铃", remain / 60, remain % 60))
                        .font(.system(size: 26, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                } else {
                    Text(AlarmScheduleCalculator.countdownDescription(to: upcoming.fireDate, from: context.date))
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(.white)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color(red: 0.16, green: 0.43, blue: 0.94), Color(red: 0.30, green: 0.27, blue: 0.85)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        )
    }

    // MARK: - Enabled Alarm Card Row (左滑出现：推迟 | 复制 | 删除)

    private func enabledAlarmRow(alarm: AlarmItem, nextOcc: ScheduledOccurrence?) -> some View {
        alarmCardContent(alarm: alarm, nextOcc: nextOcc, isDisabledStyle: false)
            .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button {
                    pendingDeleteAlarm = alarm
                } label: {
                    Text("删除")
                }
                .tint(.red)

                Button {
                    store.duplicateAlarm(alarm)
                } label: {
                    Text("复制")
                }
                .tint(Color(.systemGray2))

                Button {
                    store.toggleSkipNext(id: alarm.id)
                } label: {
                    Text(alarm.skipNextOccurrence ? "恢复" : "推迟")
                }
                .tint(.blue)
            }
            .contextMenu {
                Button {
                    store.toggleSkipNext(id: alarm.id)
                } label: {
                    Label(alarm.skipNextOccurrence ? "取消推迟跳过" : "跳过/推迟本次", systemImage: "forward.end")
                }
                if store.settings.allowAlarmPause {
                    Button {
                        store.togglePauseAlarm(id: alarm.id)
                    } label: {
                        Label(alarm.isPaused ? "恢复调度" : "暂停闹钟", systemImage: "pause.circle")
                    }
                }
                Button {
                    store.duplicateAlarm(alarm)
                } label: {
                    Label("复制闹钟", systemImage: "doc.on.doc")
                }
                Button(role: .destructive) {
                    pendingDeleteAlarm = alarm
                } label: {
                    Label("删除闹钟", systemImage: "trash")
                }
            }
    }

    // MARK: - Disabled Alarm Card Row (变灰沉底 + 左滑出现：复制 | 删除)

    private func disabledAlarmRow(alarm: AlarmItem) -> some View {
        alarmCardContent(alarm: alarm, nextOcc: nil, isDisabledStyle: true)
            .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button {
                    pendingDeleteAlarm = alarm
                } label: {
                    Text("删除")
                }
                .tint(.red)

                Button {
                    store.duplicateAlarm(alarm)
                } label: {
                    Text("复制")
                }
                .tint(Color(.systemGray2))
            }
    }

    // MARK: - 1:1 Original App Card Layout + Live MM:SS Countdown

    private func alarmCardContent(alarm: AlarmItem, nextOcc: ScheduledOccurrence?, isDisabledStyle: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            // 第一行：左侧大号时间，右侧触发日期 + 倒计时（临近 60 分钟内自动切换为实时 MM:SS）
            HStack(alignment: .firstTextBaseline) {
                Button {
                    onEditAlarm(alarm)
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(alarm.primaryTimeString)
                            .font(.system(size: 30, weight: isDisabledStyle ? .regular : .medium, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(isDisabledStyle ? Color.secondary : Color.primary)

                        if !isDisabledStyle && alarm.isPaused {
                            Text("已暂停")
                                .font(.caption2.bold())
                                .foregroundStyle(.orange)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Color.orange.opacity(0.14)))
                        } else if !isDisabledStyle && alarm.skipNextOccurrence {
                            Text("已推迟本次")
                                .font(.caption2.bold())
                                .foregroundStyle(.blue)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Color.blue.opacity(0.13)))
                        }
                    }
                }
                .buttonStyle(.plain)

                Spacer()

                if !isDisabledStyle, let nextOcc {
                    TimelineView(.periodic(from: .now, by: 1.0)) { context in
                        let remain = Int(nextOcc.fireDate.timeIntervalSince(context.date))
                        if remain > 0 && remain <= 3600 {
                            HStack(spacing: 4) {
                                Image(systemName: "timer")
                                    .font(.caption.bold())
                                Text(String(format: "%02d:%02d", remain / 60, remain % 60))
                                    .font(.subheadline.bold().monospacedDigit())
                            }
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(Color.orange.opacity(0.14)))
                        } else {
                            HStack(spacing: 5) {
                                Text(shortDateFormatter.string(from: nextOcc.fireDate))
                                    .font(.subheadline.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                Text(compactRemainingLabel(to: nextOcc.fireDate, from: context.date))
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.blue)
                            }
                        }
                    }
                }
            }

            // 第二行：左侧「标题，类型」说明，右侧橙色原生开关
            HStack(alignment: .center, spacing: 12) {
                Button {
                    onEditAlarm(alarm)
                } label: {
                    Text(cardDescriptionAttributed(for: alarm, isDisabled: isDisabledStyle))
                        .font(.subheadline)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)

                Toggle("", isOn: Binding(
                    get: { alarm.isEnabled },
                    set: { _ in
                        withAnimation(.snappy(duration: 0.25)) {
                            store.toggleAlarmEnabled(id: alarm.id)
                        }
                    }
                ))
                .labelsHidden()
                .tint(.orange)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(
                    isDisabledStyle
                    ? Color(.systemGray5).opacity(0.65)
                    : Color(.secondarySystemGroupedBackground)
                )
        )
    }

    private func cardDescriptionAttributed(for alarm: AlarmItem, isDisabled: Bool) -> AttributedString {
        let customTitle = alarm.title.trimmingCharacters(in: .whitespacesAndNewlines)
        var result = AttributedString()

        if !customTitle.isEmpty {
            var titlePart = AttributedString("\(customTitle), ")
            titlePart.foregroundColor = isDisabled ? .secondary : .primary
            result.append(titlePart)
        }

        var typePart = AttributedString(alarm.type.rawValue)
        typePart.foregroundColor = .secondary
        result.append(typePart)
        return result
    }

    private func compactRemainingLabel(to target: Date, from now: Date) -> String {
        let secs = max(0, Int(target.timeIntervalSince(now)))
        let days = secs / 86400
        if days >= 1 {
            return "\(days) 天"
        }
        let hours = max(1, secs / 3600)
        return "\(hours) 小时"
    }

    private var emptyPlaceholder: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "alarm")
                .font(.system(size: 42))
                .foregroundStyle(.secondary)
            Text(searchText.isEmpty ? "暂无闹钟，点击下方 + 号添加" : "未找到匹配的闹钟")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}
