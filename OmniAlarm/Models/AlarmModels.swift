import Foundation
import SwiftUI

enum AlarmType: String, Codable, CaseIterable, Identifiable {
    case standard = "普通闹钟"
    case shift = "轮班闹钟"
    case specificDate = "指定日期闹钟"
    case intervalCycle = "特殊周期闹钟"
    case makeupWorkday = "补班闹钟"
    case annual = "年度闹钟"
    case monthly = "月度闹钟"

    var id: String { rawValue }

    var selectorSubtitle: String {
        switch self {
        case .standard:
            return "类似系统闹钟，但可适配法定节假日和补班，支持个人加班休假和跳过"
        case .shift:
            return "用于上四休二之类的倒班和排班等特殊工作制，仅需设置一个闹钟，适合工人医生护士和教师等"
        case .specificDate:
            return "指定日期响起，可用于线上抢购和驾驶证换证等"
        case .intervalCycle:
            return "每隔几天或几周或几月或几年响一次，可用于吃药，大小周周六(周期设置为每2周周六)，补习等"
        case .makeupWorkday:
            return "仅法定补班及个人加班日响起，强烈推荐"
        case .annual:
            return "一年响一次，可用于生日和各种节日，纪念日"
        case .monthly:
            return "一个月响一次，可用于还信用卡，房贷等"
        }
    }

    var iconName: String {
        switch self {
        case .standard: return "alarm.fill"
        case .shift: return "arrow.triangle.2.circlepath.circle.fill"
        case .makeupWorkday: return "briefcase.fill"
        case .specificDate: return "calendar.badge.clock"
        case .intervalCycle: return "repeat.circle.fill"
        case .monthly: return "calendar.circle.fill"
        case .annual: return "sparkles"
        }
    }

    var badgeColor: Color {
        switch self {
        case .standard: return .blue
        case .shift: return .indigo
        case .makeupWorkday: return .orange
        case .specificDate: return .teal
        case .intervalCycle: return .cyan
        case .monthly: return .purple
        case .annual: return .pink
        }
    }
}

/// 常用轮班一键预设模板
enum ShiftPresetTemplate: String, CaseIterable, Identifiable {
    case fourOnTwoOff = "上四休二"
    case oneOnOneOff = "做一休一"
    case twoShifts = "两班倒"
    case threeShifts = "三班倒"
    case bigSmallWeek = "大小周"

    var id: String { rawValue }

    var generatedSlots: [ShiftDaySlot] {
        switch self {
        case .fourOnTwoOff:
            return [
                ShiftDaySlot(dayIndex: 1, isRinging: true, hour: 7, minute: 30),
                ShiftDaySlot(dayIndex: 2, isRinging: true, hour: 7, minute: 30),
                ShiftDaySlot(dayIndex: 3, isRinging: true, hour: 7, minute: 30),
                ShiftDaySlot(dayIndex: 4, isRinging: true, hour: 7, minute: 30),
                ShiftDaySlot(dayIndex: 5, isRinging: false, hour: 7, minute: 30),
                ShiftDaySlot(dayIndex: 6, isRinging: false, hour: 7, minute: 30)
            ]
        case .oneOnOneOff:
            return [
                ShiftDaySlot(dayIndex: 1, isRinging: true, hour: 7, minute: 30),
                ShiftDaySlot(dayIndex: 2, isRinging: false, hour: 7, minute: 30)
            ]
        case .twoShifts:
            return [
                ShiftDaySlot(dayIndex: 1, isRinging: true, hour: 8, minute: 0),
                ShiftDaySlot(dayIndex: 2, isRinging: true, hour: 20, minute: 0),
                ShiftDaySlot(dayIndex: 3, isRinging: false, hour: 8, minute: 0),
                ShiftDaySlot(dayIndex: 4, isRinging: false, hour: 8, minute: 0)
            ]
        case .threeShifts:
            return [
                ShiftDaySlot(dayIndex: 1, isRinging: true, hour: 8, minute: 0),
                ShiftDaySlot(dayIndex: 2, isRinging: true, hour: 16, minute: 0),
                ShiftDaySlot(dayIndex: 3, isRinging: true, hour: 0, minute: 0),
                ShiftDaySlot(dayIndex: 4, isRinging: false, hour: 8, minute: 0)
            ]
        case .bigSmallWeek:
            // 14天周期：大周上6休1，小周上5休2
            var slots: [ShiftDaySlot] = []
            for d in 1...14 {
                let isOff = (d == 7 || d == 13 || d == 14)
                slots.append(ShiftDaySlot(dayIndex: d, isRinging: !isOff, hour: 8, minute: 0))
            }
            return slots
        }
    }
}

/// 用户自定义地方性节假日 / 公司年假 / 自定义调休规则
struct CustomHolidayItem: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var name: String
    var isLunar: Bool = false
    var year: Int = 2026 // 仅在 repeatsAnnually == false 时限定年份
    var month: Int
    var day: Int
    var repeatsAnnually: Bool = true
    var isWorkdayMakeup: Bool = false // false = 休假(休), true = 补班(班)

    var summaryText: String {
        let calText = isLunar ? "农历" : "公历"
        let prefix = repeatsAnnually ? "每年" : "\(year)年"
        let kindText = isWorkdayMakeup ? "补班" : "放假"
        return "\(prefix)\(calText) \(month)月\(day)日 · \(kindText)"
    }
}

enum StandardRepeatMode: String, Codable, CaseIterable, Identifiable {
    case never = "永不"
    case daily = "每天"
    case statutoryWorkday = "法定工作日(含补班)"
    case statutoryHoliday = "法定节假日"
    case customWeekdays = "自定义星期"

    var id: String { rawValue }
}

enum IntervalUnit: String, Codable, CaseIterable, Identifiable {
    case day = "天"
    case week = "周"
    case month = "月"
    case year = "年"

    var id: String { rawValue }
}

enum CalendarMode: String, Codable, CaseIterable, Identifiable {
    case gregorian = "公历"
    case lunar = "农历"
    case weekday = "星期"

    var id: String { rawValue }
}

enum AdvanceNotice: Int, Codable, CaseIterable, Identifiable {
    case none = 0
    case oneDay = 1
    case threeDays = 3
    case sevenDays = 7

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .none: return "不提前"
        case .oneDay: return "提前 1 天"
        case .threeDays: return "提前 3 天"
        case .sevenDays: return "提前 7 天"
        }
    }
}

struct ShiftDaySlot: Codable, Hashable, Identifiable {
    var dayIndex: Int
    var isRinging: Bool
    var hour: Int
    var minute: Int

    var id: Int { dayIndex }

    var timeText: String {
        guard isRinging else { return "不响铃" }
        return String(format: "%d:%02d", hour, minute)
    }
}

enum LaunchAppOption: String, Codable, CaseIterable, Identifiable {
    case none = "不打开"
    case wecom = "企业微信"
    case dingtalk = "钉钉"
    case feishu = "飞书"
    case wechat = "微信"
    case alipay = "支付宝"
    case systemCalendar = "系统日历"

    var id: String { rawValue }

    var urlScheme: String? {
        switch self {
        case .none: return nil
        case .wecom: return "wxwork://"
        case .dingtalk: return "dingtalk://"
        case .feishu: return "lark://"
        case .wechat: return "weixin://"
        case .alipay: return "alipay://"
        case .systemCalendar: return "calshow://"
        }
    }
}

enum DayOverrideType: String, Codable, CaseIterable {
    case overtime = "加"
    case leave = "假"

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        switch raw {
        case "加", "班", "overtime":
            self = .overtime
        default:
            self = .leave
        }
    }

    var isVacation: Bool {
        self == .leave
    }

    var title: String {
        switch self {
        case .overtime: return "个人加班"
        case .leave: return "个人休假"
        }
    }
}

enum AppAppearanceMode: String, Codable, CaseIterable, Identifiable {
    case system = "自动"
    case light = "浅色"
    case dark = "深色"

    var id: String { rawValue }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

struct AppSettings: Codable, Equatable {
    var language: String = "简体中文"
    var biometricLockEnabled: Bool = false
    var appearance: AppAppearanceMode = .system
    var defaultDisablePowerMode: Bool = false
    var allowAlarmPause: Bool = true
    var fontScale: Double = 1.0
    var weekStartsOnMonday: Bool = false
    var sortByRingTime: Bool = true
    var useCalendarDatePicker: Bool = false
    var autoLocalBackupEnabled: Bool = true
    var skipTypePickerOnAdd: Bool = false
    var lastSelectedAlarmType: AlarmType = .standard
    var remoteHolidayBaseURL: String = "https://fastly.jsdelivr.net/gh/NateScarlet/holiday-cn@master"
}

struct AlarmItem: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var title: String = ""
    var type: AlarmType = .standard
    var hour: Int = 7
    var minute: Int = 30
    var isEnabled: Bool = true
    var isPaused: Bool = false
    var skipNextOccurrence: Bool = false
    var skippedDateKeys: Set<String> = []

    var isCheckPlan: Bool = true
    var isCheckHoliday: Bool = false

    var standardRepeat: StandardRepeatMode = .never
    var customWeekdays: Set<Int> = [2, 3, 4, 5, 6]

    var shiftCycleDays: Int = 6
    var shiftStartDate: Date = Date()
    var shiftSlots: [ShiftDaySlot] = ShiftPresetTemplate.fourOnTwoOff.generatedSlots

    var specificDate: Date = Date().addingTimeInterval(3600)

    var intervalDays: Int = 2
    var intervalUnit: IntervalUnit = .day
    var intervalStartDate: Date = Date()

    var calendarMode: CalendarMode = .gregorian
    var monthDay: Int = 30
    var annualMonth: Int = 11
    var annualDay: Int = 30
    var isLunarNewYearsEve: Bool = false
    var leapFeb29StrictSkip: Bool = false
    var weekdayOrdinal: Int = 1
    var weekdayTarget: Int = 2
    var startYear: Int? = nil
    var advanceNotice: AdvanceNotice = .none

    var soundName: String = AlarmItem.systemDefaultSoundName
    var snoozeMinutes: Int = 0 // 默认不推迟

    var useAlarmKit: Bool = true
    var powerMode: Bool = true
    var volume: Double = 10.0
    var ringCount: Int = 3
    var continuousRing: Bool = false
    var attachmentNote: String = ""
    var launchApp: LaunchAppOption = .none
    var updatedAt: Date = Date()

    var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? type.rawValue : trimmed
    }

    var primaryTimeString: String {
        if type == .shift {
            if let firstActive = shiftSlots.first(where: { $0.isRinging }) {
                return String(format: "%02d:%02d", firstActive.hour, firstActive.minute)
            }
        }
        return String(format: "%02d:%02d", hour, minute)
    }

    var snoozeLabel: String {
        snoozeMinutes <= 0 ? "不推迟(防误触)" : "\(snoozeMinutes) 分"
    }

    static let systemDefaultSoundName = "系统强闹铃 (默认穿透)"

    static let builtInSounds: [String] = [
        systemDefaultSoundName,
        "急促雷达强醒.caf",
        "黑白琴键.caf",
        "强力唤醒.caf",
        "清晨晨曦.caf",
        "元气铃音.caf"
    ]

    static let previewableBuiltInSounds: [String] = [
        "急促雷达强醒.caf",
        "黑白琴键.caf",
        "强力唤醒.caf",
        "清晨晨曦.caf",
        "元气铃音.caf"
    ]

    static func allAvailableSounds() -> [String] {
        let custom = CustomRingtoneImporter.listCustomRingtones().map(\.fileName)
        var combined = builtInSounds
        for c in custom where !combined.contains(c) {
            combined.append(c)
        }
        return combined
    }
}

struct RemindNotificationRecord: Codable, Identifiable, Equatable {
    var id: String { requestID }
    var alarmId: UUID
    var requestID: String
    var fireDate: Date
    var title: String
}

struct QuickTimerItem: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var title: String
    var icon: String
    var durationMinutes: Int
    var fireDate: Date?
    var linkedAlarmID: UUID?
    var useAlarmKit: Bool = true

    var isRunning: Bool {
        guard let fireDate else { return false }
        return fireDate > Date()
    }
}

struct LocalBackupFileInfo: Identifiable, Equatable {
    var id: String { fileName }
    var fileName: String
    var createdAt: Date
    var alarmCount: Int
    var fileSizeBytes: Int
    var fileURL: URL
}

struct PersistedAppState: Codable {
    var alarms: [AlarmItem]
    var dayOverrides: [String: DayOverrideType]
    var customHolidays: [CustomHolidayItem]
    var settings: AppSettings
    var holidayDataVersion: String
    var savedAt: Date

    init(
        alarms: [AlarmItem],
        dayOverrides: [String: DayOverrideType],
        customHolidays: [CustomHolidayItem] = [],
        settings: AppSettings,
        holidayDataVersion: String,
        savedAt: Date
    ) {
        self.alarms = alarms
        self.dayOverrides = dayOverrides
        self.customHolidays = customHolidays
        self.settings = settings
        self.holidayDataVersion = holidayDataVersion
        self.savedAt = savedAt
    }

    enum CodingKeys: String, CodingKey {
        case alarms, dayOverrides, customHolidays, settings, holidayDataVersion, savedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.alarms = try c.decode([AlarmItem].self, forKey: .alarms)
        self.dayOverrides = (try? c.decode([String: DayOverrideType].self, forKey: .dayOverrides)) ?? [:]
        self.customHolidays = (try? c.decode([CustomHolidayItem].self, forKey: .customHolidays)) ?? []
        self.settings = (try? c.decode(AppSettings.self, forKey: .settings)) ?? AppSettings()
        self.holidayDataVersion = (try? c.decode(String.self, forKey: .holidayDataVersion)) ?? HolidayCalendar.currentDataVersion
        self.savedAt = (try? c.decode(Date.self, forKey: .savedAt)) ?? Date()
    }
}
