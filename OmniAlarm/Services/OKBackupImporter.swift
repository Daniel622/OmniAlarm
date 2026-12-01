import Foundation
import Compression
import SQLite3

enum OKBackupImportError: LocalizedError {
    case invalidHeader
    case decompressionFailed
    case invalidPlist
    case missingSQLitePayload
    case sqliteOpenFailed
    case noValidAlarmsFound

    var errorDescription: String? {
        switch self {
        case .invalidHeader:
            return "不是有效的 .okbackup 备份文件（缺少 OKBKUP02 文件头）。"
        case .decompressionFailed:
            return "兼容 .okbackup 压缩数据解压失败。"
        case .invalidPlist:
            return "兼容备份属性列表解析失败。"
        case .missingSQLitePayload:
            return "兼容备份中未找到 coreData.sqlite 数据库。"
        case .sqliteOpenFailed:
            return "无法读取兼容 SQLite 闹钟数据库。"
        case .noValidAlarmsFound:
            return "备份文件中未包含有效的闹钟记录。"
        }
    }
}

/// 原生 Swift 解析兼容 `.okbackup` 格式（`OKBKUP02` + Raw Deflate + Binary Plist + CoreData SQLite `ZALARM`）
enum OKBackupImporter {
    private static let magicPrefix = Data("OKBKUP02".utf8)

    static func isOKBackupData(_ data: Data) -> Bool {
        data.count > 8 && data.prefix(8) == magicPrefix
    }

    static func parse(data: Data) throws -> PersistedAppState {
        guard isOKBackupData(data) else {
            throw OKBackupImportError.invalidHeader
        }
        let compressed = data.subdata(in: 8..<data.count)
        let decompressed = try decompressRawDeflate(compressed)

        let plistObj = try PropertyListSerialization.propertyList(from: decompressed, options: [], format: nil)
        guard let plistDict = plistObj as? [String: Any],
              let coreDataFiles = plistDict["coreDataFiles"] as? [String: Any],
              let sqliteData = coreDataFiles["coreData.sqlite"] as? Data else {
            throw OKBackupImportError.missingSQLitePayload
        }

        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("omni_okbackup_\(UUID().uuidString).sqlite")
        try sqliteData.write(to: tempURL, options: .atomic)
        defer { try? FileManager.default.removeItem(at: tempURL) }

        var db: OpaquePointer?
        guard sqlite3_open_v2(tempURL.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
            throw OKBackupImportError.sqliteOpenFailed
        }
        defer { sqlite3_close(db) }

        let sql = """
        SELECT
            ZALARMTYPE, ZHOUR, ZMINUTE, ZISENABLE, ZPAUSE,
            ZISCHECKPLAN, ZISCHECKHOLIDAY, ZISCHINESELUNAR,
            ZDAY, ZMONTH, ZYEAR, ZDATE, ZFIREDATE, ZSHIFTSTARTDATE,
            ZPERIODNUM, ZPERIODTYPE, ZWEEKDAY, ZWEEKOFMONTH,
            ZALARMID, ZALARMNAME, ZREMARK, ZSUBTITLE, ZSONGNAME,
            ZAGAINMINUTE, ZALARMCOUNTS, ZCONTINUOUSRING,
            ZUSESYSTEMALARM, ZREPEATARR, ZSHIFTARRSTR, ZEVENTURL, ZMODIFYTIME
        FROM ZALARM
        WHERE COALESCE(ZISDELETE, 0) = 0
        ORDER BY Z_PK ASC
        """

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw OKBackupImportError.sqliteOpenFailed
        }
        defer { sqlite3_finalize(stmt) }

        var alarms: [AlarmItem] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let zType = Int(sqlite3_column_int(stmt, 0))
            let hour = Int(sqlite3_column_int(stmt, 1))
            let minute = Int(sqlite3_column_int(stmt, 2))
            let isEnabled = sqlite3_column_int(stmt, 3) != 0
            let isPaused = sqlite3_column_int(stmt, 4) != 0
            let isCheckPlan = sqlite3_column_int(stmt, 5) != 0
            let isCheckHoliday = sqlite3_column_int(stmt, 6) != 0
            let isLunar = sqlite3_column_int(stmt, 7) != 0

            let day = max(1, Int(sqlite3_column_int(stmt, 8)))
            let month = max(1, Int(sqlite3_column_int(stmt, 9)))
            let zDateRef = sqlite3_column_type(stmt, 11) == SQLITE_NULL ? Date().timeIntervalSinceReferenceDate : sqlite3_column_double(stmt, 11)
            let zFireRef = sqlite3_column_type(stmt, 12) == SQLITE_NULL ? zDateRef : sqlite3_column_double(stmt, 12)
            let zShiftRef = sqlite3_column_type(stmt, 13) == SQLITE_NULL ? zDateRef : sqlite3_column_double(stmt, 13)

            let periodNum = max(1, Int(sqlite3_column_int(stmt, 14)))
            let periodType = Int(sqlite3_column_int(stmt, 15))
            let weekday = max(1, min(7, Int(sqlite3_column_int(stmt, 16))))
            let weekOfMonth = max(1, min(5, Int(sqlite3_column_int(stmt, 17))))

            let idStr = columnString(stmt, 18) ?? ""
            let alarmID = UUID(uuidString: idStr) ?? UUID()
            let title = columnString(stmt, 19) ?? ""
            let remark = columnString(stmt, 20) ?? ""
            let subtitle = columnString(stmt, 21) ?? ""
            let rawSong = (columnString(stmt, 22) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let soundName = (rawSong.isEmpty || rawSong == "无.caf") ? AlarmItem.systemDefaultSoundName : rawSong

            let ringCount = max(1, Int(sqlite3_column_int(stmt, 24)))
            let continuousRing = sqlite3_column_int(stmt, 25) != 0
            let repeatArrStr = columnString(stmt, 27) ?? "[]"
            let shiftArrStr = columnString(stmt, 28) ?? ""
            let eventURL = (columnString(stmt, 29) ?? "").lowercased()
            let modifyMs = sqlite3_column_double(stmt, 30)

            let mappedType: AlarmType
            switch zType {
            case 0: mappedType = .standard
            case 1: mappedType = .monthly
            case 2: mappedType = .annual
            case 3: mappedType = .shift
            case 4: mappedType = .specificDate
            case 5: mappedType = .makeupWorkday
            case 6: mappedType = .intervalCycle
            default: mappedType = .specificDate
            }

            let repeatParsed = parseRepeatArray(repeatArrStr)
            let standardRepeat: StandardRepeatMode
            var customWeekdays: Set<Int> = [2, 3, 4, 5, 6]
            if repeatParsed.isEmpty {
                standardRepeat = .never
            } else if Set(repeatParsed) == Set(1...7) {
                standardRepeat = .daily
            } else {
                standardRepeat = .customWeekdays
                customWeekdays = Set(repeatParsed)
            }

            let intervalUnit: IntervalUnit
            switch periodType {
            case 2: intervalUnit = .month
            case 3: intervalUnit = .year
            default: intervalUnit = .day
            }

            let parsedShift = parseShiftSlots(shiftArrStr, defaultHour: hour, defaultMinute: minute)
            let note = remark.isEmpty ? subtitle : remark
            let launchApp: LaunchAppOption
            if eventURL.contains("wxwork") { launchApp = .wecom }
            else if eventURL.contains("dingtalk") { launchApp = .dingtalk }
            else if eventURL.contains("lark") { launchApp = .feishu }
            else if eventURL.contains("weixin") { launchApp = .wechat }
            else if eventURL.contains("alipay") { launchApp = .alipay }
            else if eventURL.contains("calshow") { launchApp = .systemCalendar }
            else { launchApp = .none }

            let updatedAt = modifyMs > 1_000_000_000_000
                ? Date(timeIntervalSince1970: modifyMs / 1000.0)
                : Date()

            let item = AlarmItem(
                id: alarmID,
                title: title,
                type: mappedType,
                hour: hour,
                minute: minute,
                isEnabled: isEnabled,
                isPaused: isPaused,
                isCheckPlan: isCheckPlan,
                isCheckHoliday: isCheckHoliday,
                standardRepeat: standardRepeat,
                customWeekdays: customWeekdays,
                shiftCycleDays: max(2, parsedShift.count),
                shiftStartDate: Date(timeIntervalSinceReferenceDate: zShiftRef),
                shiftSlots: parsedShift.isEmpty ? ShiftPresetTemplate.fourOnTwoOff.generatedSlots : parsedShift,
                specificDate: Date(timeIntervalSinceReferenceDate: zFireRef),
                intervalDays: periodNum,
                intervalUnit: intervalUnit,
                intervalStartDate: Date(timeIntervalSinceReferenceDate: zDateRef),
                calendarMode: isLunar ? .lunar : .gregorian,
                monthDay: min(31, day),
                annualMonth: min(12, month),
                annualDay: min(31, day),
                weekdayOrdinal: weekOfMonth,
                weekdayTarget: weekday,
                soundName: soundName,
                snoozeMinutes: 0,
                useAlarmKit: true,
                powerMode: true,
                volume: 10.0,
                ringCount: ringCount,
                continuousRing: continuousRing,
                attachmentNote: note,
                launchApp: launchApp,
                updatedAt: updatedAt
            )
            alarms.append(item)
        }

        guard !alarms.isEmpty else {
            throw OKBackupImportError.noValidAlarmsFound
        }

        return PersistedAppState(
            alarms: alarms,
            dayOverrides: [:],
            customHolidays: [],
            settings: AppSettings(),
            holidayDataVersion: HolidayCalendar.currentDataVersion,
            savedAt: Date()
        )
    }

    private static func columnString(_ stmt: OpaquePointer, _ idx: Int32) -> String? {
        guard sqlite3_column_type(stmt, idx) != SQLITE_NULL,
              let cStr = sqlite3_column_text(stmt, idx) else {
            return nil
        }
        return String(cString: cStr)
    }

    private static func parseRepeatArray(_ str: String) -> [Int] {
        guard let data = str.data(using: .utf8),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [Any] else {
            return []
        }
        return arr.compactMap { elem -> Int? in
            if let num = elem as? Int, (1...7).contains(num) { return num }
            if let s = elem as? String, let num = Int(s), (1...7).contains(num) { return num }
            return nil
        }
    }

    private static func parseShiftSlots(_ str: String, defaultHour: Int, defaultMinute: Int) -> [ShiftDaySlot] {
        guard !str.isEmpty,
              let data = str.data(using: .utf8),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              !arr.isEmpty else {
            return []
        }
        return arr.enumerated().map { idx, dict in
            let isRing = (dict["isRing"] as? Bool) ?? ((dict["isRing"] as? Int ?? 1) != 0)
            let h = (dict["hour"] as? Int) ?? defaultHour
            let m = (dict["minute"] as? Int) ?? defaultMinute
            return ShiftDaySlot(dayIndex: idx + 1, isRinging: isRing, hour: h, minute: m)
        }
    }

    private static func decompressRawDeflate(_ compressed: Data) throws -> Data {
        var stream = compression_stream(dst_ptr: UnsafeMutablePointer<UInt8>(bitPattern: 1)!, dst_size: 0, src_ptr: UnsafePointer<UInt8>(bitPattern: 1)!, src_size: 0, state: nil)
        let initStatus = compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB)
        guard initStatus != COMPRESSION_STATUS_ERROR else {
            throw OKBackupImportError.decompressionFailed
        }
        defer { compression_stream_destroy(&stream) }

        let chunkSize = 64 * 1024
        var output = Data()
        let dstBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: chunkSize)
        defer { dstBuffer.deallocate() }

        return try compressed.withUnsafeBytes { srcRaw in
            guard let srcBase = srcRaw.bindMemory(to: UInt8.self).baseAddress else {
                throw OKBackupImportError.decompressionFailed
            }
            stream.src_ptr = srcBase
            stream.src_size = compressed.count

            while true {
                stream.dst_ptr = dstBuffer
                stream.dst_size = chunkSize
                let status = compression_stream_process(&stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                let produced = chunkSize - stream.dst_size
                if produced > 0 {
                    output.append(dstBuffer, count: produced)
                }
                if status == COMPRESSION_STATUS_END {
                    return output
                }
                if status == COMPRESSION_STATUS_ERROR || (produced == 0 && stream.src_size == 0) {
                    throw OKBackupImportError.decompressionFailed
                }
            }
        }
    }
}
