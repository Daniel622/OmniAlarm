import SwiftUI

struct ScheduleCalendarView: View {
    @Bindable var store: AlarmStore
    var onEditAlarm: (AlarmItem) -> Void

    @State private var anchorMonthStart: Date = {
        let cal = Calendar(identifier: .gregorian)
        let comps = cal.dateComponents([.year, .month], from: Date())
        return cal.date(from: comps) ?? Date()
    }()
    @State private var monthOffset: Int? = 0
    @State private var selectedDate: Date = Calendar.current.startOfDay(for: Date())
    @State private var showingScheduleRuleHelp: Bool = false

    private var displayedMonthDate: Date {
        calendar.date(byAdding: .month, value: monthOffset ?? 0, to: anchorMonthStart) ?? anchorMonthStart
    }

    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.locale = Locale(identifier: "zh_CN")
        cal.firstWeekday = store.settings.weekStartsOnMonday ? 2 : 1
        return cal
    }

    private var weekdayHeaders: [String] {
        if store.settings.weekStartsOnMonday {
            return ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]
        } else {
            return ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    calendarTopBar
                    badgeLegendStrip
                    weekdayHeaderRow
                    monthGridView
                    selectedDateDetailSection
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 135)
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationBarHidden(true)
            .alert("四级优先级矩阵说明", isPresented: $showingScheduleRuleHelp) {
                Button("知道了", role: .cancel) {}
            } message: {
                Text("当多种日期规则重叠时，严格按以下优先级生效：\n\n1. 单次跳过 (Pass) 最高优先\n2. 个人日程：「加」强制响铃 /「假」强制休息\n3. 法定调休：「班」法定补班 /「休」法定假日\n4. 常规周期：按轮班取模或星期重复执行")
            }
        }
    }

    private var calendarTopBar: some View {
        let year = calendar.component(.year, from: displayedMonthDate)
        let month = calendar.component(.month, from: displayedMonthDate)

        return HStack(alignment: .center) {
            HStack(spacing: 8) {
                Menu {
                    Button("回到今天") {
                        let today = calendar.startOfDay(for: Date())
                        withAnimation(.snappy(duration: 0.28)) {
                            monthOffset = 0
                            selectedDate = today
                        }
                    }
                    Button("上个月") { shiftMonth(by: -1) }
                    Button("下个月") { shiftMonth(by: 1) }
                } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 4) {
                            Text("\(month)月")
                                .font(.system(size: 24, weight: .bold))
                                .foregroundStyle(.primary)
                            Image(systemName: "chevron.down")
                                .font(.caption.bold())
                                .foregroundStyle(.secondary)
                        }
                        Text(String(year))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                HStack(spacing: 3) {
                    Image(systemName: "star.fill")
                        .font(.system(size: 8))
                        .foregroundStyle(.yellow)
                    Text("法定日历")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.red.opacity(0.88))
                )
            }

            Spacer()

            HStack(spacing: 12) {
                Button("加班") {
                    store.setDayOverride(.overtime, for: selectedDate)
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.blue)

                Button("休假") {
                    store.setDayOverride(.leave, for: selectedDate)
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.blue)

                Button("删除") {
                    store.setDayOverride(nil, for: selectedDate)
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.blue)

                Button {
                    showingScheduleRuleHelp = true
                } label: {
                    Image(systemName: "exclamationmark.circle")
                        .font(.title3)
                        .foregroundStyle(.blue)
                }
            }
        }
    }

    private var badgeLegendStrip: some View {
        HStack(spacing: 8) {
            legendItem(badge: .statutoryHoliday, label: "法定假")
            legendItem(badge: .statutoryMakeup, label: "补班")
            legendItem(badge: .personalLeave, label: "休假")
            legendItem(badge: .personalOvertime, label: "加班")
            Spacer(minLength: 4)
            Text("左右滑动切月")
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .padding(.horizontal, 2)
    }

    private func legendItem(badge: CalendarBadgeKind, label: String) -> some View {
        HStack(spacing: 3) {
            Text(badge.text)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 15, height: 15)
                .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(badge.color))
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
        }
    }

    private var weekdayHeaderRow: some View {
        HStack(spacing: 0) {
            ForEach(weekdayHeaders, id: \.self) { label in
                Text(label)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary.opacity(0.8))
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.top, 4)
    }

    private var monthGridView: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 0) {
                ForEach(-120...120, id: \.self) { offset in
                    monthGridPage(for: offset)
                        .containerRelativeFrame(.horizontal)
                        .id(offset)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $monthOffset)
        .frame(height: 362)
        .onChange(of: monthOffset) { _, _ in
            UISelectionFeedbackGenerator().selectionChanged()
        }
    }

    private func monthGridPage(for offset: Int) -> some View {
        let monthDate = calendar.date(byAdding: .month, value: offset, to: anchorMonthStart) ?? anchorMonthStart
        let days = generateMonthGridDates(for: monthDate)
        let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 7)

        return LazyVGrid(columns: columns, spacing: 10) {
            ForEach(Array(days.enumerated()), id: \.offset) { _, dateOpt in
                if let date = dateOpt {
                    dayCell(for: date)
                } else {
                    Color.clear.frame(height: 52)
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func dayCell(for date: Date) -> some View {
        let isToday = calendar.isDateInToday(date)
        let isSelected = calendar.isDate(date, inSameDayAs: selectedDate)
        let dayNumber = calendar.component(.day, from: date)
        let weekday = calendar.component(.weekday, from: date)
        let isWeekend = (weekday == 1 || weekday == 7)
        let badge = HolidayCalendar.calendarBadge(for: date, overrides: store.dayOverrides, calendar: calendar)
        let statutory = HolidayCalendar.statutoryEntry(for: date, calendar: calendar)

        let isRestHighlight = (badge == .personalLeave) ||
            (badge == nil && isWeekend) ||
            (badge == .statutoryHoliday)

        return Button {
            withAnimation(.snappy(duration: 0.18)) {
                selectedDate = date
            }
        } label: {
            ZStack(alignment: .topTrailing) {
                VStack(spacing: 2) {
                    Text(isToday ? "今" : "\(dayNumber)")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(
                            isToday ? Color.white : (isRestHighlight ? Color.red : Color.primary)
                        )
                    Text(HolidayCalendar.lunarShortSubtitle(for: date, calendar: calendar))
                        .font(.system(size: 11))
                        .foregroundStyle(isToday ? Color.white.opacity(0.92) : (statutory?.isHoliday == true ? Color.red.opacity(0.85) : Color.secondary))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 52)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(
                            isToday
                            ? Color.red
                            : (isSelected ? Color.blue.opacity(0.14) : Color(.secondarySystemGroupedBackground).opacity(0.85))
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(isSelected ? Color.blue : Color.clear, lineWidth: 1.5)
                )

                if let badge {
                    Text(badge.text)
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(isToday ? .white : badge.color)
                        .padding(.top, 3)
                        .padding(.trailing, 4)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private var selectedDateDetailSection: some View {
        let key = HolidayCalendar.dateKey(for: selectedDate, calendar: calendar)
        let isToday = calendar.isDateInToday(selectedDate)
        let matchingRows = alarmsForSelectedDay()

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("\(key)\(isToday ? "(今天)" : "")")
                    .font(.headline)
                Text("· \(HolidayCalendar.lunarFullDescription(for: selectedDate))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                if let override = store.dayOverrides[key] {
                    Text(override.title)
                        .font(.caption2.bold())
                        .foregroundStyle(override == .overtime ? .blue : .green)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill((override == .overtime ? Color.blue : Color.green).opacity(0.14)))
                }
            }
            .padding(.top, 6)

            if matchingRows.isEmpty {
                VStack(spacing: 8) {
                    Text("没有闹钟")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 28)
                }
            } else {
                ForEach(matchingRows, id: \.alarm.id) { item in
                    let isDaySkipped = item.alarm.skippedDateKeys.contains(key)
                    HStack {
                        Button {
                            onEditAlarm(item.alarm)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 8) {
                                    Text(String(format: "%02d:%02d", item.hour, item.minute))
                                        .font(.title3.bold().monospacedDigit())
                                        .strikethrough(isDaySkipped)
                                    Text(item.alarm.displayTitle)
                                        .font(.subheadline.weight(.semibold))
                                    Text(item.alarm.type.rawValue)
                                        .font(.caption2)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Capsule().fill(Color.blue.opacity(0.12)))
                                        .foregroundStyle(.blue)
                                }
                                Text(isDaySkipped ? "已单独跳过此日期响铃" : item.reason)
                                    .font(.caption)
                                    .foregroundStyle(isDaySkipped ? .orange : .secondary)
                            }
                        }
                        .buttonStyle(.plain)

                        Spacer()

                        Button {
                            store.toggleSingleDateSkip(alarmID: item.alarm.id, date: selectedDate)
                        } label: {
                            Text(isDaySkipped ? "恢复当天" : "跳过当天")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(isDaySkipped ? .green : .orange)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .background(
                                    Capsule().fill((isDaySkipped ? Color.green : Color.orange).opacity(0.14))
                                )
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(14)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(Color(.secondarySystemGroupedBackground))
                    )
                }
            }
        }
    }

    private func alarmsForSelectedDay() -> [(alarm: AlarmItem, hour: Int, minute: Int, reason: String)] {
        var result: [(AlarmItem, Int, Int, String)] = []
        for alarm in store.displayedAlarms where alarm.isEnabled && !alarm.isPaused {
            let check = AlarmScheduleCalculator.matchOnDay(
                alarm: alarm,
                day: selectedDate,
                overrides: store.dayOverrides,
                calendar: calendar,
                respectSingleDaySkip: false
            )
            if check.matches {
                result.append((alarm, check.hour, check.minute, check.reason))
            }
        }
        return result
    }

    private func shiftMonth(by delta: Int) {
        let current = monthOffset ?? 0
        let target = max(-120, min(120, current + delta))
        withAnimation(.snappy(duration: 0.28)) {
            monthOffset = target
        }
    }

    private func generateMonthGridDates(for monthDate: Date) -> [Date?] {
        let comps = calendar.dateComponents([.year, .month], from: monthDate)
        guard let firstOfMonth = calendar.date(from: comps),
              let range = calendar.range(of: .day, in: .month, for: firstOfMonth) else {
            return []
        }
        let firstWeekday = calendar.component(.weekday, from: firstOfMonth)
        let leadingEmpty = (firstWeekday - calendar.firstWeekday + 7) % 7

        var cells: [Date?] = Array(repeating: nil, count: leadingEmpty)
        for day in range {
            if let d = calendar.date(byAdding: .day, value: day - 1, to: firstOfMonth) {
                cells.append(d)
            }
        }
        while cells.count < 42 {
            cells.append(nil)
        }
        return cells
    }
}
