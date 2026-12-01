import Foundation

struct ScheduledOccurrence: Equatable, Identifiable {
    var id: String { "\(alarmID.uuidString)_\(Int(fireDate.timeIntervalSince1970))" }
    var alarmID: UUID
    var fireDate: Date
    var reason: String
    var isSkippedByRule: Bool
}

/// 核心闹钟调度推算引擎
/// - 严格遵循四级优先级矩阵：`单次跳过 (Pass) > 个人日程加班/休假 (Plan) > 法定节假日/法定补班 (Holiday) > 常规/轮班周期 (Repeat / Shift)`
/// - 全链路基于 `Calendar` 日历组件（年/月/日/时/分）推算，严禁 `+ 86400` 秒硬编码，天然免疫夏令时（23/25小时）与跨时区偏移。
enum AlarmScheduleCalculator {

    static func matchOnDay(
        alarm: AlarmItem,
        day: Date,
        overrides: [String: DayOverrideType],
        calendar: Calendar = .current,
        respectSingleDaySkip: Bool = true
    ) -> (matches: Bool, hour: Int, minute: Int, reason: String) {
        let startOfDay = calendar.startOfDay(for: day)
        let key = HolidayCalendar.dateKey(for: startOfDay, calendar: calendar)
        let defaultRing = preferredRingHourMinute(for: alarm, on: startOfDay, calendar: calendar)

        // ==========================================
        // 优先级 1：检查单次日期跳过 (`Pass`)
        // ==========================================
        if respectSingleDaySkip && alarm.skippedDateKeys.contains(key) {
            return (false, defaultRing.hour, defaultRing.minute, "已单独跳过该日期")
        }

        // 日期纪念类闹钟（指定日期 / 月度 / 年度）先处理提前提醒目标日映射
        let isDateEventAlarm = (alarm.type == .specificDate || alarm.type == .monthly || alarm.type == .annual)

        // ==========================================
        // 优先级 2：检查个人日程 (`Plan`: 加 / 假)
        // ==========================================
        if alarm.isCheckPlan, !isDateEventAlarm, let plan = overrides[key] {
            if plan.isVacation {
                return (false, defaultRing.hour, defaultRing.minute, "个人休假跳过")
            } else {
                return (true, defaultRing.hour, defaultRing.minute, "个人加班响铃")
            }
        }
        // 对于开启了 `isCheckPlan` 的纪念/月度类闹钟，个人休假仅在不强制加班误触发的前提下处理
        if alarm.isCheckPlan, isDateEventAlarm, overrides[key] == .leave {
            return (false, defaultRing.hour, defaultRing.minute, "个人休假跳过")
        }

        // ==========================================
        // 优先级 3：检查法定节假日与法定补班 (`Holiday`)
        // ==========================================
        let statutory = HolidayCalendar.statutoryEntry(for: startOfDay, calendar: calendar)

        // 专属补班闹钟 (`isOnlyAlarmMakeUpWork`)：仅在法定补班（或已被上方 Plan 个人加班捕获）时响铃
        if alarm.type == .makeupWorkday {
            if let statutory, statutory.isWork {
                return (true, alarm.hour, alarm.minute, statutory.name)
            }
            return (false, alarm.hour, alarm.minute, "非调休补班日")
        }

        let enforceStatutoryHolidayCheck = alarm.isCheckHoliday ||
            (alarm.type == .standard && (alarm.standardRepeat == .statutoryWorkday || alarm.standardRepeat == .statutoryHoliday))

        if enforceStatutoryHolidayCheck, !isDateEventAlarm {
            if alarm.type == .standard && alarm.standardRepeat == .statutoryHoliday {
                if let statutory {
                    return (statutory.isHoliday, alarm.hour, alarm.minute, statutory.isHoliday ? statutory.name : "法定补班跳过")
                }
                let wd = calendar.component(.weekday, from: startOfDay)
                let isWeekend = (wd == 1 || wd == 7)
                return (isWeekend, alarm.hour, alarm.minute, isWeekend ? "周末休息日" : "工作日跳过")
            } else {
                // Workday / Shift with `isCheckHoliday == true`
                if let statutory {
                    if statutory.isHoliday {
                        return (false, defaultRing.hour, defaultRing.minute, "法定\(statutory.name)跳过")
                    }
                    if statutory.isWork {
                        return (true, defaultRing.hour, defaultRing.minute, "法定\(statutory.name)响铃")
                    }
                }
            }
        }

        // ==========================================
        // 优先级 4：常规重复 / 倒班取模 / 特殊周期 / 农历公历纪念日
        // ==========================================
        let targetEventDay: Date
        if (alarm.type == .monthly || alarm.type == .annual) && alarm.advanceNotice.rawValue > 0 {
            targetEventDay = calendar.date(byAdding: .day, value: alarm.advanceNotice.rawValue, to: startOfDay) ?? startOfDay
        } else {
            targetEventDay = startOfDay
        }

        switch alarm.type {
        case .standard:
            switch alarm.standardRepeat {
            case .never:
                return (true, alarm.hour, alarm.minute, "单次普通闹钟")
            case .daily:
                return (true, alarm.hour, alarm.minute, "每天重复")
            case .statutoryWorkday:
                let wd = calendar.component(.weekday, from: startOfDay)
                let ok = (wd >= 2 && wd <= 6)
                return (ok, alarm.hour, alarm.minute, ok ? "法定工作日" : "周末休息")
            case .statutoryHoliday:
                let wd = calendar.component(.weekday, from: startOfDay)
                let ok = (wd == 1 || wd == 7)
                return (ok, alarm.hour, alarm.minute, ok ? "法定节假日/周末" : "工作日跳过")
            case .customWeekdays:
                let wd = calendar.component(.weekday, from: startOfDay)
                let ok = alarm.customWeekdays.contains(wd)
                return (ok, alarm.hour, alarm.minute, ok ? HolidayCalendar.weekdayShortChinese(wd) : "非选定星期")
            }

        case .shift:
            let n = max(1, alarm.shiftSlots.count)
            let anchor = calendar.startOfDay(for: alarm.shiftStartDate)
            let deltaDays = calendar.dateComponents([.day], from: anchor, to: startOfDay).day ?? 0
            // 负数取模安全修正：避免 shiftStartDate 在未来或系统时间回拨时产生负索引越界
            let index = ((deltaDays % n) + n) % n
            let slot = alarm.shiftSlots[index]
            if slot.isRinging {
                return (true, slot.hour, slot.minute, "轮班第 \(slot.dayIndex) 天")
            } else {
                return (false, slot.hour, slot.minute, "轮班第 \(slot.dayIndex) 天(休)")
            }

        case .makeupWorkday:
            return (false, alarm.hour, alarm.minute, "非补班日")

        case .specificDate:
            let targetStart = calendar.startOfDay(for: alarm.specificDate)
            let ok = (targetStart == startOfDay)
            return (ok, alarm.hour, alarm.minute, ok ? "指定日期响铃" : "非指定日期")

        case .intervalCycle:
            let step = max(1, alarm.intervalDays)
            let anchor = calendar.startOfDay(for: alarm.intervalStartDate)
            let ok = matchesInterval(from: anchor, to: startOfDay, step: step, unit: alarm.intervalUnit, calendar: calendar)
            return (ok, alarm.hour, alarm.minute, ok ? "每 \(step) \(alarm.intervalUnit.rawValue)周期" : "非周期日")

        case .monthly:
            let matches = matchesMonthly(alarm: alarm, eventDay: targetEventDay, calendar: calendar)
            let suffix = alarm.advanceNotice == .none ? "月度闹钟" : "月度(\(alarm.advanceNotice.label))"
            return (matches, alarm.hour, alarm.minute, suffix)

        case .annual:
            if let startYear = alarm.startYear {
                let y = calendar.component(.year, from: targetEventDay)
                if y < startYear {
                    return (false, alarm.hour, alarm.minute, "未到起始年份 \(startYear)")
                }
            }
            let matches = matchesAnnual(alarm: alarm, eventDay: targetEventDay, calendar: calendar)
            var suffix = alarm.advanceNotice == .none ? "年度闹钟" : "年度(\(alarm.advanceNotice.label))"
            if matches && alarm.calendarMode == .lunar && alarm.isLunarNewYearsEve {
                suffix = "农历除夕闹钟"
            } else if matches, let startYear = alarm.startYear {
                let y = calendar.component(.year, from: targetEventDay)
                if y > startYear {
                    suffix += " · 第\(y - startYear)周年"
                }
            }
            return (matches, alarm.hour, alarm.minute, suffix)
        }
    }

    // MARK: - Interval, Monthly & Annual Component Matchers

    private static func preferredRingHourMinute(for alarm: AlarmItem, on dayStart: Date, calendar: Calendar) -> (hour: Int, minute: Int) {
        if alarm.type == .shift, !alarm.shiftSlots.isEmpty {
            let n = alarm.shiftSlots.count
            let anchor = calendar.startOfDay(for: alarm.shiftStartDate)
            let deltaDays = calendar.dateComponents([.day], from: anchor, to: dayStart).day ?? 0
            let index = ((deltaDays % n) + n) % n
            let slot = alarm.shiftSlots[index]
            if slot.isRinging {
                return (slot.hour, slot.minute)
            }
            if let firstActive = alarm.shiftSlots.first(where: { $0.isRinging }) {
                return (firstActive.hour, firstActive.minute)
            }
        }
        return (alarm.hour, alarm.minute)
    }

    private static func matchesInterval(from anchor: Date, to target: Date, step: Int, unit: IntervalUnit, calendar: Calendar) -> Bool {
        switch unit {
        case .day:
            let diff = calendar.dateComponents([.day], from: anchor, to: target).day ?? 0
            return diff >= 0 && (diff % step == 0)
        case .week:
            let diff = calendar.dateComponents([.day], from: anchor, to: target).day ?? 0
            return diff >= 0 && (diff % (step * 7) == 0)
        case .month:
            let comps = calendar.dateComponents([.month, .day], from: anchor, to: target)
            guard let months = comps.month, months >= 0, months % step == 0 else { return false }
            guard let expected = calendar.date(byAdding: .month, value: months, to: anchor) else { return false }
            return calendar.isDate(expected, inSameDayAs: target)
        case .year:
            let comps = calendar.dateComponents([.year], from: anchor, to: target)
            guard let years = comps.year, years >= 0, years % step == 0 else { return false }
            guard let expected = calendar.date(byAdding: .year, value: years, to: anchor) else { return false }
            return calendar.isDate(expected, inSameDayAs: target)
        }
    }

    private static func matchesMonthly(alarm: AlarmItem, eventDay: Date, calendar: Calendar) -> Bool {
        switch alarm.calendarMode {
        case .gregorian:
            let day = calendar.component(.day, from: eventDay)
            let range = calendar.range(of: .day, in: .month, for: eventDay) ?? 1..<32
            let clampedTarget = min(alarm.monthDay, range.upperBound - 1)
            return day == clampedTarget
        case .lunar:
            let lunar = HolidayCalendar.lunarComponents(for: eventDay, timeZone: calendar.timeZone)
            return lunar.day == min(30, max(1, alarm.monthDay))
        case .weekday:
            let wd = calendar.component(.weekday, from: eventDay)
            let wdOrd = calendar.component(.weekdayOrdinal, from: eventDay)
            return wd == alarm.weekdayTarget && wdOrd == alarm.weekdayOrdinal
        }
    }

    private static func matchesAnnual(alarm: AlarmItem, eventDay: Date, calendar: Calendar) -> Bool {
        switch alarm.calendarMode {
        case .gregorian:
            let m = calendar.component(.month, from: eventDay)
            let d = calendar.component(.day, from: eventDay)
            guard m == alarm.annualMonth else { return false }
            let range = calendar.range(of: .day, in: .month, for: eventDay) ?? 1..<32
            let maxDayInMonth = range.upperBound - 1
            if alarm.annualMonth == 2 && alarm.annualDay == 29 && maxDayInMonth == 28 {
                if alarm.leapFeb29StrictSkip {
                    return false // 严格仅闰年 2 月 29 日触发
                } else {
                    return d == 28 // 平年自动兜底 2 月 28 日触发
                }
            }
            return d == min(alarm.annualDay, maxDayInMonth)
        case .lunar:
            if alarm.isLunarNewYearsEve {
                return HolidayCalendar.isLunarNewYearsEve(eventDay, calendar: calendar)
            }
            let lunar = HolidayCalendar.lunarComponents(for: eventDay, timeZone: calendar.timeZone)
            return !lunar.isLeapMonth && lunar.month == alarm.annualMonth && lunar.day == min(30, max(1, alarm.annualDay))
        case .weekday:
            let m = calendar.component(.month, from: eventDay)
            let wd = calendar.component(.weekday, from: eventDay)
            let wdOrd = calendar.component(.weekdayOrdinal, from: eventDay)
            return m == alarm.annualMonth && wd == alarm.weekdayTarget && wdOrd == alarm.weekdayOrdinal
        }
    }

    // MARK: - Next Concrete Fire Dates (DST & Timezone Safe)

    static func nextOccurrences(
        for alarm: AlarmItem,
        from referenceDate: Date = Date(),
        count: Int = 5,
        overrides: [String: DayOverrideType] = [:],
        calendar: Calendar = .current
    ) -> [ScheduledOccurrence] {
        guard alarm.isEnabled && !alarm.isPaused && count > 0 else { return [] }

        if alarm.type == .standard && alarm.standardRepeat == .never {
            if alarm.skipNextOccurrence { return [] }
            let todayStart = calendar.startOfDay(for: referenceDate)
            for offset in 0...1 {
                guard let candidateDay = calendar.date(byAdding: .day, value: offset, to: todayStart),
                      let fireDate = calendar.date(bySettingHour: alarm.hour, minute: alarm.minute, second: 0, of: candidateDay) else {
                    continue
                }
                let key = HolidayCalendar.dateKey(for: candidateDay, calendar: calendar)
                if fireDate > referenceDate && !alarm.skippedDateKeys.contains(key) {
                    return [ScheduledOccurrence(alarmID: alarm.id, fireDate: fireDate, reason: "单次响铃", isSkippedByRule: false)]
                }
            }
            return []
        }

        if alarm.type == .specificDate {
            if alarm.skipNextOccurrence { return [] }
            let dayStart = calendar.startOfDay(for: alarm.specificDate)
            let check = matchOnDay(alarm: alarm, day: dayStart, overrides: overrides, calendar: calendar, respectSingleDaySkip: true)
            guard check.matches,
                  let fireDate = calendar.date(bySettingHour: check.hour, minute: check.minute, second: 0, of: dayStart),
                  fireDate > referenceDate else {
                return []
            }
            return [ScheduledOccurrence(alarmID: alarm.id, fireDate: fireDate, reason: check.reason, isSkippedByRule: false)]
        }

        var results: [ScheduledOccurrence] = []
        let startDay = calendar.startOfDay(for: referenceDate)
        var skippedFirstValid = false
        // Support 4-year search horizon so strict leap-year Feb 29 (`leapFeb29StrictSkip = true`) finds next leap year!
        let maxSearchDays = (alarm.type == .annual || (alarm.type == .intervalCycle && alarm.intervalUnit == .year)) ? 1500 : 400

        for dayOffset in 0...maxSearchDays {
            guard let day = calendar.date(byAdding: .day, value: dayOffset, to: startDay) else { continue }
            let check = matchOnDay(
                alarm: alarm,
                day: day,
                overrides: overrides,
                calendar: calendar,
                respectSingleDaySkip: true
            )
            guard check.matches,
                  let fireDate = calendar.date(bySettingHour: check.hour, minute: check.minute, second: 0, of: day),
                  fireDate > referenceDate else {
                continue
            }

            if alarm.skipNextOccurrence && !skippedFirstValid {
                skippedFirstValid = true
                continue
            }

            results.append(ScheduledOccurrence(
                alarmID: alarm.id,
                fireDate: fireDate,
                reason: check.reason,
                isSkippedByRule: false
            ))
            if results.count >= count {
                break
            }
        }
        return results
    }

    static func nextFireDate(
        for alarm: AlarmItem,
        from referenceDate: Date = Date(),
        overrides: [String: DayOverrideType] = [:],
        calendar: Calendar = .current
    ) -> Date? {
        nextOccurrences(for: alarm, from: referenceDate, count: 1, overrides: overrides, calendar: calendar).first?.fireDate
    }

    static func countdownDescription(to targetDate: Date, from now: Date = Date()) -> String {
        let interval = max(0, Int(targetDate.timeIntervalSince(now)))
        let days = interval / 86400
        let hours = (interval % 86400) / 3600
        let minutes = max(1, (interval % 3600) / 60)
        if days > 0 {
            return "\(days) 天 \(hours) 小时后响铃"
        } else if hours > 0 {
            return "\(hours) 小时 \(minutes) 分钟后响铃"
        } else {
            return "\(minutes) 分钟后响铃"
        }
    }
}
