import Foundation
import SwiftUI

struct HolidayDayEntry: Codable, Equatable {
    var date: String
    var isHoliday: Bool
    var isWork: Bool
    var name: String
}

struct HolidayYearBundle: Codable, Equatable {
    var year: Int
    var version: Int?
    var countryCode: String?
    var days: [HolidayDayEntry]
}

/// 兼容开源 `holiday-cn` 远端 JSON 格式 (`{ "year": 2027, "days": [{ "name": "元旦", "date": "2027-01-01", "isOffDay": true }] }`)
private struct OpenHolidayCNBundle: Codable {
    struct DayItem: Codable {
        var name: String
        var date: String
        var isOffDay: Bool
    }
    var year: Int
    var days: [DayItem]
}

enum CalendarBadgeKind: Equatable {
    case personalOvertime // 加
    case personalLeave    // 假
    case statutoryMakeup  // 班
    case statutoryHoliday // 休

    var text: String {
        switch self {
        case .personalOvertime: return "加"
        case .personalLeave: return "假"
        case .statutoryMakeup: return "班"
        case .statutoryHoliday: return "休"
        }
    }

    var color: Color {
        switch self {
        case .personalOvertime: return .blue
        case .personalLeave: return .purple
        case .statutoryMakeup: return .orange
        case .statutoryHoliday: return .green
        }
    }
}

enum HolidayCalendar {
    static let currentDataVersion = "2026-2027 预置 + 在线动态扩展版 (v3.0)"

    private static let lock = NSRecursiveLock()
    private static var dynamicCachedTable: [String: HolidayDayEntry] = loadMergedTableFromDiskAndBundle()
    private static var activeCustomHolidays: [CustomHolidayItem] = []

    static var cachedHolidayDirectoryURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("OmniAlarm/Holidays", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func updateActiveCustomHolidays(_ items: [CustomHolidayItem]) {
        lock.lock()
        activeCustomHolidays = items
        lock.unlock()
    }

    static func reloadCachedHolidays() {
        let reloaded = loadMergedTableFromDiskAndBundle()
        lock.lock()
        dynamicCachedTable = reloaded
        lock.unlock()
    }

    /// Parses either native `HolidayYearBundle` JSON or `holiday-cn` JSON data and caches it to disk for `year`.
    static func importHolidayJSONData(_ data: Data) throws -> (year: Int, count: Int) {
        let decoder = JSONDecoder()
        var normalizedBundle: HolidayYearBundle?

        if let native = try? decoder.decode(HolidayYearBundle.self, from: data), !native.days.isEmpty {
            normalizedBundle = native
        } else if let openCN = try? decoder.decode(OpenHolidayCNBundle.self, from: data), !openCN.days.isEmpty {
            let mapped = openCN.days.map {
                HolidayDayEntry(
                    date: $0.date,
                    isHoliday: $0.isOffDay,
                    isWork: !$0.isOffDay,
                    name: $0.name
                )
            }
            normalizedBundle = HolidayYearBundle(year: openCN.year, version: 1, countryCode: "CN", days: mapped)
        }

        guard let bundle = normalizedBundle else {
            throw CocoaError(.coderReadCorrupt)
        }

        let outData = try JSONEncoder().encode(bundle)
        let targetURL = cachedHolidayDirectoryURL.appendingPathComponent("\(bundle.year).json")
        try outData.write(to: targetURL, options: .atomic)
        reloadCachedHolidays()
        return (bundle.year, bundle.days.count)
    }

    static func removeCachedHoliday(year: Int) {
        let targetURL = cachedHolidayDirectoryURL.appendingPathComponent("\(year).json")
        try? FileManager.default.removeItem(at: targetURL)
        reloadCachedHolidays()
    }

    /// Online sync for currentYear and currentYear + 1 from remote static JSON host
    static func syncFromRemote(baseURLString: String, years: [Int]) async -> (syncedYears: [Int], totalEntries: Int) {
        let trimmedBase = baseURLString.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        var synced: [Int] = []
        var total = 0

        for y in years {
            guard let url = URL(string: "\(trimmedBase)/\(y).json") else { continue }
            var req = URLRequest(url: url)
            req.timeoutInterval = 8.0
            if let (data, resp) = try? await URLSession.shared.data(for: req),
               let http = resp as? HTTPURLResponse,
               (200...299).contains(http.statusCode),
               let parsed = try? importHolidayJSONData(data) {
                synced.append(parsed.year)
                total += parsed.count
            }
        }
        return (synced, total)
    }

    static func dateKey(for date: Date, calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", comps.year ?? 2026, comps.month ?? 1, comps.day ?? 1)
    }

    static func date(fromKey key: String, calendar: Calendar = .current) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    static var statutoryTable: [String: HolidayDayEntry] {
        lock.lock()
        defer { lock.unlock() }
        return dynamicCachedTable
    }

    /// Evaluates custom user holidays first, then downloaded/bundled statutory JSON table
    static func statutoryEntry(
        for date: Date,
        customHolidays: [CustomHolidayItem]? = nil,
        calendar: Calendar = .current
    ) -> HolidayDayEntry? {
        let key = dateKey(for: date, calendar: calendar)
        lock.lock()
        let customs = customHolidays ?? activeCustomHolidays
        let table = dynamicCachedTable
        lock.unlock()

        if let customHit = matchCustomHoliday(on: date, key: key, items: customs, calendar: calendar) {
            return customHit
        }
        return table[key]
    }

    private static func matchCustomHoliday(
        on date: Date,
        key: String,
        items: [CustomHolidayItem],
        calendar: Calendar
    ) -> HolidayDayEntry? {
        guard !items.isEmpty else { return nil }
        let gComps = calendar.dateComponents([.year, .month, .day], from: date)
        let gYear = gComps.year ?? 0
        let gMonth = gComps.month ?? 1
        let lunar = lunarComponents(for: date, timeZone: calendar.timeZone)
        let lunarGregorianYear = (gMonth <= 2 && lunar.month >= 11) ? (gYear - 1) : gYear

        for item in items {
            if !item.repeatsAnnually {
                let effectiveYear = item.isLunar ? lunarGregorianYear : gYear
                if effectiveYear != item.year {
                    continue
                }
            }
            let matched: Bool
            if item.isLunar {
                matched = !lunar.isLeapMonth && lunar.month == item.month && lunar.day == item.day
            } else {
                matched = (gComps.month == item.month && gComps.day == item.day)
            }
            if matched {
                return HolidayDayEntry(
                    date: key,
                    isHoliday: !item.isWorkdayMakeup,
                    isWork: item.isWorkdayMakeup,
                    name: item.name
                )
            }
        }
        return nil
    }

    static func calendarBadge(
        for date: Date,
        overrides: [String: DayOverrideType],
        calendar: Calendar = .current
    ) -> CalendarBadgeKind? {
        let key = dateKey(for: date, calendar: calendar)
        if let plan = overrides[key] {
            return plan == .overtime ? .personalOvertime : .personalLeave
        }
        if let stat = statutoryEntry(for: date, calendar: calendar) {
            if stat.isWork { return .statutoryMakeup }
            if stat.isHoliday { return .statutoryHoliday }
        }
        return nil
    }

    // MARK: - Chinese Lunar Calendar & New Year's Eve

    private static let lunarMonthNames = [
        "正月", "二月", "三月", "四月", "五月", "六月",
        "七月", "八月", "九月", "十月", "冬月", "腊月"
    ]

    private static let lunarDayNames = [
        "初一", "初二", "初三", "初四", "初五", "初六", "初七", "初八", "初九", "初十",
        "十一", "十二", "十三", "十四", "十五", "十六", "十七", "十八", "十九", "二十",
        "廿一", "廿二", "廿三", "廿四", "廿五", "廿六", "廿七", "廿八", "廿九", "三十"
    ]

    static func lunarComponents(for date: Date, timeZone: TimeZone = .current) -> (month: Int, day: Int, isLeapMonth: Bool) {
        var chineseCal = Calendar(identifier: .chinese)
        chineseCal.timeZone = timeZone
        let comps = chineseCal.dateComponents([.month, .day, .isLeapMonth], from: date)
        return (comps.month ?? 1, comps.day ?? 1, comps.isLeapMonth ?? false)
    }

    static func isLunarNewYearsEve(_ date: Date, calendar: Calendar = .current) -> Bool {
        let dayStart = calendar.startOfDay(for: date)
        guard let nextDay = calendar.date(byAdding: .day, value: 1, to: dayStart) else {
            return false
        }
        let tomorrowLunar = lunarComponents(for: nextDay, timeZone: calendar.timeZone)
        return !tomorrowLunar.isLeapMonth && tomorrowLunar.month == 1 && tomorrowLunar.day == 1
    }

    static func lunarShortSubtitle(for date: Date, calendar: Calendar = .current) -> String {
        if let stat = statutoryEntry(for: date, calendar: calendar), stat.isHoliday {
            if stat.name == "除夕" { return "除夕" }
            let prevDay = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: date))
            let prevName = prevDay.flatMap { statutoryEntry(for: $0, calendar: calendar)?.name }
            if prevName != stat.name {
                return String(stat.name.prefix(4))
            }
        }
        if isLunarNewYearsEve(date, calendar: calendar) {
            return "除夕"
        }
        let lunar = lunarComponents(for: date, timeZone: calendar.timeZone)
        if lunar.day == 1 {
            let idx = max(0, min(lunarMonthNames.count - 1, lunar.month - 1))
            return (lunar.isLeapMonth ? "闰" : "") + lunarMonthNames[idx]
        }
        let dIdx = max(0, min(lunarDayNames.count - 1, lunar.day - 1))
        return lunarDayNames[dIdx]
    }

    static func lunarFullDescription(for date: Date, calendar: Calendar = .current) -> String {
        let lunar = lunarComponents(for: date, timeZone: calendar.timeZone)
        let mIdx = max(0, min(lunarMonthNames.count - 1, lunar.month - 1))
        let dIdx = max(0, min(lunarDayNames.count - 1, lunar.day - 1))
        let eveSuffix = isLunarNewYearsEve(date, calendar: calendar) ? " (除夕)" : ""
        return "农历\((lunar.isLeapMonth ? "闰" : ""))\(lunarMonthNames[mIdx])\(lunarDayNames[dIdx])\(eveSuffix)"
    }

    static func weekdayShortChinese(_ weekday: Int) -> String {
        switch weekday {
        case 1: return "周日"
        case 2: return "周一"
        case 3: return "周二"
        case 4: return "周三"
        case 5: return "周四"
        case 6: return "周五"
        case 7: return "周六"
        default: return ""
        }
    }

    private static func loadMergedTableFromDiskAndBundle() -> [String: HolidayDayEntry] {
        var table: [String: HolidayDayEntry] = [:]
        let decoder = JSONDecoder()

        // 1. Embedded fallback baseline
        for year in [2026, 2027] {
            for item in fallbackEntries(for: year) {
                table[item.date] = item
            }
        }

        // 2. Bundled JSON resources (`2026.json`, `2027.json`, etc.)
        let candidateBundles = [Bundle.main] + Bundle.allBundles
        for year in 2025...2032 {
            for b in candidateBundles {
                if let url = b.url(forResource: "\(year)", withExtension: "json"),
                   let data = try? Data(contentsOf: url),
                   let parsed = try? decoder.decode(HolidayYearBundle.self, from: data) {
                    for item in parsed.days {
                        table[item.date] = item
                    }
                    break
                }
            }
        }

        // 3. Sandbox downloaded remote overrides (`Application Support/OmniAlarm/Holidays/*.json`)
        if let cachedFiles = try? FileManager.default.contentsOfDirectory(
            at: cachedHolidayDirectoryURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) {
            for url in cachedFiles where url.pathExtension == "json" {
                if let data = try? Data(contentsOf: url),
                   let parsed = try? decoder.decode(HolidayYearBundle.self, from: data) {
                    for item in parsed.days {
                        table[item.date] = item
                    }
                }
            }
        }

        return table
    }

    private static func fallbackEntries(for year: Int) -> [HolidayDayEntry] {
        if year == 2026 {
            return [
                HolidayDayEntry(date: "2026-01-01", isHoliday: true, isWork: false, name: "元旦"),
                HolidayDayEntry(date: "2026-01-02", isHoliday: true, isWork: false, name: "元旦"),
                HolidayDayEntry(date: "2026-01-03", isHoliday: true, isWork: false, name: "元旦"),
                HolidayDayEntry(date: "2026-01-04", isHoliday: false, isWork: true, name: "元旦补班"),
                HolidayDayEntry(date: "2026-02-14", isHoliday: false, isWork: true, name: "春节补班"),
                HolidayDayEntry(date: "2026-02-16", isHoliday: true, isWork: false, name: "除夕"),
                HolidayDayEntry(date: "2026-02-17", isHoliday: true, isWork: false, name: "春节"),
                HolidayDayEntry(date: "2026-02-28", isHoliday: false, isWork: true, name: "春节补班"),
                HolidayDayEntry(date: "2026-04-26", isHoliday: false, isWork: true, name: "劳动节补班"),
                HolidayDayEntry(date: "2026-05-01", isHoliday: true, isWork: false, name: "劳动节"),
                HolidayDayEntry(date: "2026-05-09", isHoliday: false, isWork: true, name: "劳动节补班"),
                HolidayDayEntry(date: "2026-09-20", isHoliday: false, isWork: true, name: "国庆补班"),
                HolidayDayEntry(date: "2026-10-01", isHoliday: true, isWork: false, name: "国庆"),
                HolidayDayEntry(date: "2026-10-02", isHoliday: true, isWork: false, name: "国庆"),
                HolidayDayEntry(date: "2026-10-03", isHoliday: true, isWork: false, name: "国庆"),
                HolidayDayEntry(date: "2026-10-10", isHoliday: false, isWork: true, name: "国庆补班")
            ]
        } else {
            return [
                HolidayDayEntry(date: "2027-01-01", isHoliday: true, isWork: false, name: "元旦"),
                HolidayDayEntry(date: "2027-01-02", isHoliday: true, isWork: false, name: "元旦"),
                HolidayDayEntry(date: "2027-01-03", isHoliday: true, isWork: false, name: "元旦"),
                HolidayDayEntry(date: "2027-01-31", isHoliday: false, isWork: true, name: "春节补班"),
                HolidayDayEntry(date: "2027-02-05", isHoliday: true, isWork: false, name: "除夕"),
                HolidayDayEntry(date: "2027-02-06", isHoliday: true, isWork: false, name: "春节"),
                HolidayDayEntry(date: "2027-02-13", isHoliday: false, isWork: true, name: "春节补班"),
                HolidayDayEntry(date: "2027-10-01", isHoliday: true, isWork: false, name: "国庆"),
                HolidayDayEntry(date: "2027-10-09", isHoliday: false, isWork: true, name: "国庆补班")
            ]
        }
    }
}
