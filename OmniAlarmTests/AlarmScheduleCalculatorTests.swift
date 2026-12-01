import XCTest
import AVFoundation
@testable import OmniAlarm

final class AlarmScheduleCalculatorTests: XCTestCase {

    private var gregorian: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        cal.locale = Locale(identifier: "zh_CN")
        return cal
    }

    private func makeDate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 8, _ minute: Int = 0, calendar: Calendar? = nil) -> Date {
        let cal = calendar ?? gregorian
        return cal.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: 0))!
    }

    // MARK: - 1. 64 条通知上限与 60 条滚动队列裁剪/释放回填测试

    func testRolling60NotificationQueueCapAndSlotRelease() {
        let ref = makeDate(2026, 11, 30, 6, 0)
        // 构造 20 个传统模式连发闹钟（20 * 8天 * 3连发 = 480 条候选通知，远超 iOS 64 条上限）
        var alarms: [AlarmItem] = []
        for i in 0..<20 {
            let a = AlarmItem(
                title: "压力测试闹钟_\(i)",
                type: .standard,
                hour: 7 + (i % 10),
                minute: (i * 3) % 60,
                isEnabled: true,
                standardRepeat: .daily,
                useAlarmKit: false,
                powerMode: true,
                ringCount: 3
            )
            alarms.append(a)
        }

        let queue = AlarmKitEngine.buildRollingNotificationQueue(
            alarms: alarms,
            overrides: [:],
            referenceDate: ref,
            maxSlots: 60,
            calendar: gregorian
        )

        // 严格裁剪到前 60 条（预留 4 条给贪睡/倒计时），且严格按 fireDate 升序不乱序
        XCTAssertEqual(queue.count, 60)
        for idx in 1..<queue.count {
            XCTAssertLessThanOrEqual(queue[idx - 1].record.fireDate, queue[idx].record.fireDate)
        }

        // 关闭最早触发的第 0 号闹钟后，验证其配额立即释放并由后续日期通知补齐满 60 条
        let disabledID = alarms[0].id
        alarms[0].isEnabled = false
        let refilledQueue = AlarmKitEngine.buildRollingNotificationQueue(
            alarms: alarms,
            overrides: [:],
            referenceDate: ref,
            maxSlots: 60,
            calendar: gregorian
        )
        XCTAssertEqual(refilledQueue.count, 60)
        XCTAssertFalse(refilledQueue.contains(where: { $0.record.alarmId == disabledID }))
    }

    // MARK: - 2. 跨年元旦、闰年 2 月 29 日双策略与农历除夕（廿九/三十）反推测试

    func testCrossYearNewYearAndLeapYearFeb29AndLunarNewYearsEve() {
        // 2.1 12月31日推算次年元旦（2027-01-01 ~ 01-03 法定元旦放假跳过 -> 2027-01-04 周一响铃）
        let workdayAlarm = AlarmItem(
            title: "跨年工作日测试",
            type: .standard,
            hour: 8,
            minute: 0,
            standardRepeat: .statutoryWorkday
        )
        let dec31AfterRing = makeDate(2026, 12, 31, 9, 0)
        let nextWork = AlarmScheduleCalculator.nextFireDate(for: workdayAlarm, from: dec31AfterRing, calendar: gregorian)
        XCTAssertEqual(HolidayCalendar.dateKey(for: nextWork!, calendar: gregorian), "2027-01-04")

        // 2.2 闰年 2 月 29 日纪念日：策略 A (平年 2 月 28 日兜底) vs 策略 B (严格仅闰年触发)
        var feb29FallbackAlarm = AlarmItem(
            title: "闰年229兜底",
            type: .annual,
            hour: 9,
            minute: 0,
            calendarMode: .gregorian,
            annualMonth: 2,
            annualDay: 29,
            leapFeb29StrictSkip: false
        )
        let feb1_2027 = makeDate(2027, 2, 1, 8, 0)
        let fallbackFire = AlarmScheduleCalculator.nextFireDate(for: feb29FallbackAlarm, from: feb1_2027, calendar: gregorian)
        XCTAssertEqual(HolidayCalendar.dateKey(for: fallbackFire!, calendar: gregorian), "2027-02-28")

        feb29FallbackAlarm.leapFeb29StrictSkip = true
        let strictLeapFire = AlarmScheduleCalculator.nextFireDate(for: feb29FallbackAlarm, from: feb1_2027, calendar: gregorian)
        XCTAssertEqual(HolidayCalendar.dateKey(for: strictLeapFire!, calendar: gregorian), "2028-02-29")

        // 2.3 农历除夕反推：兼容腊月廿九（2026-02-16，次日 2026-02-17 正月初一）与腊月三十（2030-02-02，次日 2030-02-03 正月初一）
        let eveAlarm = AlarmItem(
            title: "除夕守岁提醒",
            type: .annual,
            hour: 18,
            minute: 0,
            calendarMode: .lunar,
            isLunarNewYearsEve: true
        )
        let eve2026 = AlarmScheduleCalculator.matchOnDay(alarm: eveAlarm, day: makeDate(2026, 2, 16), overrides: [:], calendar: gregorian)
        XCTAssertTrue(eve2026.matches, "2026-02-16 为腊月廿九除夕，必须准确命中")
        let notEve2026 = AlarmScheduleCalculator.matchOnDay(alarm: eveAlarm, day: makeDate(2026, 2, 15), overrides: [:], calendar: gregorian)
        XCTAssertFalse(notEve2026.matches)

        let eve2030 = AlarmScheduleCalculator.matchOnDay(alarm: eveAlarm, day: makeDate(2030, 2, 2), overrides: [:], calendar: gregorian)
        XCTAssertTrue(eve2030.matches, "2030-02-02 为腊月三十除夕，必须准确命中")
    }

    // MARK: - 3. 倒班负数取模防越界测试（shiftStartDate 在未来 / 系统时间回拨）

    func testNegativeModuloWhenShiftStartDateInFuture() {
        // 排班起始日设为未来 2026-12-10，当前时间为 2026-11-30 (deltaDays = -10)
        // ((-10 % 6) + 6) % 6 == 2 -> 命中 index 2 (第 3 天: 20:00 晚班)
        let futureAnchor = makeDate(2026, 12, 10, 0, 0)
        let shiftAlarm = AlarmItem(
            title: "未来基准日轮班",
            type: .shift,
            shiftCycleDays: 6,
            shiftStartDate: futureAnchor,
            shiftSlots: [
                ShiftDaySlot(dayIndex: 1, isRinging: true, hour: 7, minute: 30),
                ShiftDaySlot(dayIndex: 2, isRinging: true, hour: 7, minute: 30),
                ShiftDaySlot(dayIndex: 3, isRinging: true, hour: 20, minute: 0),
                ShiftDaySlot(dayIndex: 4, isRinging: true, hour: 20, minute: 0),
                ShiftDaySlot(dayIndex: 5, isRinging: false, hour: 7, minute: 30),
                ShiftDaySlot(dayIndex: 6, isRinging: false, hour: 7, minute: 30)
            ]
        )

        let checkNov30 = AlarmScheduleCalculator.matchOnDay(
            alarm: shiftAlarm,
            day: makeDate(2026, 11, 30),
            overrides: [:],
            calendar: gregorian
        )
        XCTAssertTrue(checkNov30.matches)
        XCTAssertEqual(checkNov30.hour, 20)
        XCTAssertEqual(checkNov30.minute, 0)

        // 2026-12-02 -> deltaDays = -8 -> ((-8 % 6) + 6) % 6 == 4 -> 第 5 天休息日
        let checkDec02 = AlarmScheduleCalculator.matchOnDay(
            alarm: shiftAlarm,
            day: makeDate(2026, 12, 2),
            overrides: [:],
            calendar: gregorian
        )
        XCTAssertFalse(checkDec02.matches)
    }

    // MARK: - 4. 多规则冲突四级优先级矩阵测试 (`Pass > Plan > Holiday > Shift`)

    func testFourTierPriorityMatrixConflictResolution() {
        // 构造一个开启了 `isCheckPlan = true` 与 `isCheckHoliday = true` 的 6 天轮班闹钟
        // 设 2026-10-06 为第 1 天，则 2026-10-10 (周六，国庆法定补班日) 为第 5 天(原轮班休息日)
        var shiftAlarm = AlarmItem(
            title: "优先级冲突轮班",
            type: .shift,
            isCheckPlan: true,
            isCheckHoliday: true,
            shiftCycleDays: 6,
            shiftStartDate: makeDate(2026, 10, 6),
            shiftSlots: [
                ShiftDaySlot(dayIndex: 1, isRinging: true, hour: 7, minute: 30),
                ShiftDaySlot(dayIndex: 2, isRinging: true, hour: 7, minute: 30),
                ShiftDaySlot(dayIndex: 3, isRinging: true, hour: 7, minute: 30),
                ShiftDaySlot(dayIndex: 4, isRinging: true, hour: 7, minute: 30),
                ShiftDaySlot(dayIndex: 5, isRinging: false, hour: 7, minute: 30),
                ShiftDaySlot(dayIndex: 6, isRinging: false, hour: 7, minute: 30)
            ]
        )

        // 冲突 A：2026-10-10 既是“倒班休息日”又是“法定补班 (`班`)” -> Holiday > Shift -> 强制响铃！
        let oct10StatutoryMakeup = AlarmScheduleCalculator.matchOnDay(
            alarm: shiftAlarm,
            day: makeDate(2026, 10, 10),
            overrides: [:],
            calendar: gregorian
        )
        XCTAssertTrue(oct10StatutoryMakeup.matches)

        // 冲突 B：2026-10-06 既是“倒班第1天工作日”又是“国庆法定假日 (`休`)” -> Holiday > Shift -> 不响铃！
        let oct06Holiday = AlarmScheduleCalculator.matchOnDay(
            alarm: shiftAlarm,
            day: makeDate(2026, 10, 6),
            overrides: [:],
            calendar: gregorian
        )
        XCTAssertFalse(oct06Holiday.matches)

        // 冲突 C：2026-10-06 国庆节当天用户手动设为“个人加班 (`加`)” -> Plan > Holiday -> 强制响铃！
        let overridesWithOvertime: [String: DayOverrideType] = ["2026-10-06": .overtime]
        let oct06PlanOvertime = AlarmScheduleCalculator.matchOnDay(
            alarm: shiftAlarm,
            day: makeDate(2026, 10, 6),
            overrides: overridesWithOvertime,
            calendar: gregorian
        )
        XCTAssertTrue(oct06PlanOvertime.matches)

        // 验证日历预览结果与实际注册的 nextFireDate 完全一致
        let nextFromOct06Morning = AlarmScheduleCalculator.nextFireDate(
            for: shiftAlarm,
            from: makeDate(2026, 10, 6, 6, 0),
            overrides: overridesWithOvertime,
            calendar: gregorian
        )
        XCTAssertEqual(HolidayCalendar.dateKey(for: nextFromOct06Morning!, calendar: gregorian), "2026-10-06")

        // 冲突 D：在个人加班日再叠加“单日跳过 (`Pass`)” -> Pass > Plan -> 跳过不响！
        shiftAlarm.skippedDateKeys.insert("2026-10-06")
        let oct06Skipped = AlarmScheduleCalculator.matchOnDay(
            alarm: shiftAlarm,
            day: makeDate(2026, 10, 6),
            overrides: overridesWithOvertime,
            calendar: gregorian
        )
        XCTAssertFalse(oct06Skipped.matches)
    }

    // MARK: - 5. 夏令时 (23/25小时切换日) 与跨时区无偏移测试

    func testDaylightSavingTimeTransitionZeroHourDrift() {
        var laCal = Calendar(identifier: .gregorian)
        laCal.timeZone = TimeZone(identifier: "America/Los_Angeles")!

        let dailyAlarm = AlarmItem(
            title: "夏令时防偏移测试",
            type: .intervalCycle,
            hour: 7,
            minute: 30,
            intervalDays: 1,
            intervalUnit: .day,
            intervalStartDate: makeDate(2026, 3, 7, 0, 0, calendar: laCal)
        )

        // 2026-03-08 是北美进入夏令时切换日（当天仅 23 小时）；若错误使用 +86400 秒会偏移成 08:30
        let refBeforeDST = makeDate(2026, 3, 7, 8, 0, calendar: laCal)
        let occurrences = AlarmScheduleCalculator.nextOccurrences(
            for: dailyAlarm,
            from: refBeforeDST,
            count: 3,
            calendar: laCal
        )
        XCTAssertEqual(occurrences.count, 3)
        for occ in occurrences {
            let comps = laCal.dateComponents([.hour, .minute], from: occ.fireDate)
            XCTAssertEqual(comps.hour, 7, "夏令时切换前后必须始终保持当地 07:30，零偏移")
            XCTAssertEqual(comps.minute, 30)
        }
    }

    // MARK: - 6. 浮动星期、多维间隔与本地毫秒级自动备份恢复测试

    @MainActor
    func testFloatingWeekdayAndLocalAutoBackupIntegrity() {
        // 每年 5 月第 2 个星期日（母亲节：2026-05-10）
        let mothersDayAlarm = AlarmItem(
            title: "母亲节提醒",
            type: .annual,
            hour: 9,
            minute: 0,
            calendarMode: .weekday,
            annualMonth: 5,
            weekdayOrdinal: 2,
            weekdayTarget: 1 // 周日
        )
        let may1 = makeDate(2026, 5, 1, 8, 0)
        let fire = AlarmScheduleCalculator.nextFireDate(for: mothersDayAlarm, from: may1, calendar: gregorian)
        XCTAssertEqual(HolidayCalendar.dateKey(for: fire!, calendar: gregorian), "2026-05-10")

        // 本地自动备份与恢复验证
        let store = AlarmStore(loadFromDisk: false)
        let custom = AlarmItem(title: "v2架构备份验证", type: .intervalCycle, hour: 6, minute: 45, intervalDays: 2, intervalUnit: .week)
        store.upsertAlarm(custom)
        store.refreshBackupList()

        XCTAssertFalse(store.backupRecords.isEmpty)
        let latestBackup = store.backupRecords[0]
        store.deleteAlarm(id: custom.id)
        XCTAssertFalse(store.alarms.contains(where: { $0.id == custom.id }))

        store.restoreFromBackup(latestBackup)
        XCTAssertTrue(store.alarms.contains(where: { $0.title == "v2架构备份验证" }))

        // 验证默认新建闹钟为「不推迟」(snoozeMinutes == 0)
        let defaultAlarm = AlarmItem()
        XCTAssertEqual(defaultAlarm.snoozeMinutes, 0)
        XCTAssertEqual(defaultAlarm.snoozeLabel, "不推迟(防误触)")

        // 验证左滑复制闹钟与一键清空已关闭闹钟
        let countBeforeDup = store.alarms.count
        store.duplicateAlarm(custom)
        XCTAssertEqual(store.alarms.count, countBeforeDup + 1)

        if let firstID = store.alarms.first?.id {
            store.toggleAlarmEnabled(id: firstID)
            XCTAssertTrue(store.alarms.contains(where: { !$0.isEnabled }))
            store.deleteAllDisabledAlarms()
            XCTAssertFalse(store.alarms.contains(where: { !$0.isEnabled }))
        }
    }

    // MARK: - 7. v3.0 五大轮班预设模板排班准确性验证

    func testAllFiveShiftPresetTemplatesSchedulingAccuracy() {
        let anchor = makeDate(2026, 11, 2, 0, 0) // 2026-11-02 周一

        // 7.1 上四休二 (6天周期: D1~D4 07:30响, D5~D6 休)
        let fourOnTwoOff = AlarmItem(
            title: "上四休二测试",
            type: .shift,
            isCheckPlan: false,
            isCheckHoliday: false,
            shiftCycleDays: ShiftPresetTemplate.fourOnTwoOff.generatedSlots.count,
            shiftStartDate: anchor,
            shiftSlots: ShiftPresetTemplate.fourOnTwoOff.generatedSlots
        )
        XCTAssertEqual(fourOnTwoOff.shiftSlots.count, 6)
        for offset in 0..<7 {
            let day = gregorian.date(byAdding: .day, value: offset, to: anchor)!
            let res = AlarmScheduleCalculator.matchOnDay(alarm: fourOnTwoOff, day: day, overrides: [:], calendar: gregorian)
            let expectedRing = (offset % 6) < 4
            XCTAssertEqual(res.matches, expectedRing, "上四休二 offset=\(offset) 匹配异常")
            if expectedRing {
                XCTAssertEqual(res.hour, 7)
                XCTAssertEqual(res.minute, 30)
            }
        }

        // 7.2 做一休一 (2天周期: D1 07:30响, D2 休)
        let oneOnOneOff = AlarmItem(
            title: "做一休一测试",
            type: .shift,
            isCheckPlan: false,
            isCheckHoliday: false,
            shiftCycleDays: ShiftPresetTemplate.oneOnOneOff.generatedSlots.count,
            shiftStartDate: anchor,
            shiftSlots: ShiftPresetTemplate.oneOnOneOff.generatedSlots
        )
        XCTAssertEqual(oneOnOneOff.shiftSlots.count, 2)
        for offset in 0..<4 {
            let day = gregorian.date(byAdding: .day, value: offset, to: anchor)!
            let res = AlarmScheduleCalculator.matchOnDay(alarm: oneOnOneOff, day: day, overrides: [:], calendar: gregorian)
            XCTAssertEqual(res.matches, offset % 2 == 0)
        }

        // 7.3 两班倒 (4天周期: D1 08:00白班, D2 20:00夜班, D3~D4 休)
        let twoShifts = AlarmItem(
            title: "两班倒测试",
            type: .shift,
            isCheckPlan: false,
            isCheckHoliday: false,
            shiftCycleDays: ShiftPresetTemplate.twoShifts.generatedSlots.count,
            shiftStartDate: anchor,
            shiftSlots: ShiftPresetTemplate.twoShifts.generatedSlots
        )
        XCTAssertEqual(twoShifts.shiftSlots.count, 4)
        let d0Two = AlarmScheduleCalculator.matchOnDay(alarm: twoShifts, day: anchor, overrides: [:], calendar: gregorian)
        let d1Two = AlarmScheduleCalculator.matchOnDay(alarm: twoShifts, day: gregorian.date(byAdding: .day, value: 1, to: anchor)!, overrides: [:], calendar: gregorian)
        let d2Two = AlarmScheduleCalculator.matchOnDay(alarm: twoShifts, day: gregorian.date(byAdding: .day, value: 2, to: anchor)!, overrides: [:], calendar: gregorian)
        let d3Two = AlarmScheduleCalculator.matchOnDay(alarm: twoShifts, day: gregorian.date(byAdding: .day, value: 3, to: anchor)!, overrides: [:], calendar: gregorian)
        XCTAssertTrue(d0Two.matches && d0Two.hour == 8 && d0Two.minute == 0)
        XCTAssertTrue(d1Two.matches && d1Two.hour == 20 && d1Two.minute == 0)
        XCTAssertFalse(d2Two.matches)
        XCTAssertFalse(d3Two.matches)

        // 7.4 三班倒 (4天周期: D1 08:00早, D2 16:00中, D3 00:00夜, D4 休)
        let threeShifts = AlarmItem(
            title: "三班倒测试",
            type: .shift,
            isCheckPlan: false,
            isCheckHoliday: false,
            shiftCycleDays: ShiftPresetTemplate.threeShifts.generatedSlots.count,
            shiftStartDate: anchor,
            shiftSlots: ShiftPresetTemplate.threeShifts.generatedSlots
        )
        XCTAssertEqual(threeShifts.shiftSlots.count, 4)
        let d0Three = AlarmScheduleCalculator.matchOnDay(alarm: threeShifts, day: anchor, overrides: [:], calendar: gregorian)
        let d1Three = AlarmScheduleCalculator.matchOnDay(alarm: threeShifts, day: gregorian.date(byAdding: .day, value: 1, to: anchor)!, overrides: [:], calendar: gregorian)
        let d2Three = AlarmScheduleCalculator.matchOnDay(alarm: threeShifts, day: gregorian.date(byAdding: .day, value: 2, to: anchor)!, overrides: [:], calendar: gregorian)
        let d3Three = AlarmScheduleCalculator.matchOnDay(alarm: threeShifts, day: gregorian.date(byAdding: .day, value: 3, to: anchor)!, overrides: [:], calendar: gregorian)
        XCTAssertTrue(d0Three.matches && d0Three.hour == 8 && d0Three.minute == 0)
        XCTAssertTrue(d1Three.matches && d1Three.hour == 16 && d1Three.minute == 0)
        XCTAssertTrue(d2Three.matches && d2Three.hour == 0 && d2Three.minute == 0)
        XCTAssertFalse(d3Three.matches)

        // 7.5 14天大小周 (大周 D1~D6 上班 D7 休; 小周 D8~D12 上班 D13~D14 休; D15 循环回 D1)
        let bigSmall = AlarmItem(
            title: "大小周测试",
            type: .shift,
            isCheckPlan: false,
            isCheckHoliday: false,
            shiftCycleDays: ShiftPresetTemplate.bigSmallWeek.generatedSlots.count,
            shiftStartDate: anchor,
            shiftSlots: ShiftPresetTemplate.bigSmallWeek.generatedSlots
        )
        XCTAssertEqual(bigSmall.shiftSlots.count, 14)
        for offset in 0..<15 {
            let day = gregorian.date(byAdding: .day, value: offset, to: anchor)!
            let res = AlarmScheduleCalculator.matchOnDay(alarm: bigSmall, day: day, overrides: [:], calendar: gregorian)
            let dayInCycle = (offset % 14) + 1
            let shouldBeOff = (dayInCycle == 7 || dayInCycle == 13 || dayInCycle == 14)
            XCTAssertEqual(res.matches, !shouldBeOff, "大小周第 \(dayInCycle) 天排班结果不符")
            if !shouldBeOff {
                XCTAssertEqual(res.hour, 8)
                XCTAssertEqual(res.minute, 0)
            }
        }
    }

    // MARK: - 8. v3.0 自定义 40 秒长音频自动裁剪至 <=29s 并转码写入 Library/Sounds 测试

    func testCustomLongAudio40sTrimmingAndCafConversionToLibrarySounds() throws {
        let sampleRate: Double = 44_100.0
        let sourceDurationSeconds: Double = 40.0
        let totalFrames = AVAudioFrameCount(sampleRate * sourceDurationSeconds)

        let tempWavURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("qa_synth_40s_\(UUID().uuidString).wav")
        let preferredName = "QA_AutoTrim_40s_\(UUID().uuidString.prefix(8))"
        var importedFileName: String?

        defer {
            try? FileManager.default.removeItem(at: tempWavURL)
            if let importedFileName {
                CustomRingtoneImporter.deleteCustomRingtone(fileName: importedFileName)
            }
        }

        // 动态合成 40 秒 44.1kHz 正弦波 .wav 测试文件
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
              let pcmBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: totalFrames) else {
            XCTFail("无法初始化音频 PCM 缓冲区")
            return
        }
        pcmBuffer.frameLength = totalFrames
        if let channelData = pcmBuffer.floatChannelData?[0] {
            let freq = 440.0
            for i in 0..<Int(totalFrames) {
                channelData[i] = Float(sin(2.0 * .pi * freq * Double(i) / sampleRate) * 0.25)
            }
        }

        let wavSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsFloatKey: false
        ]
        do {
            let wavFile = try AVAudioFile(
                forWriting: tempWavURL,
                settings: wavSettings,
                commonFormat: format.commonFormat,
                interleaved: format.isInterleaved
            )
            try wavFile.write(from: pcmBuffer)
        }

        // 执行导入与自动裁剪转码
        let imported = try CustomRingtoneImporter.importAndConvertAudio(
            from: tempWavURL,
            preferredBaseName: preferredName
        )
        importedFileName = imported.fileName

        // 断言输出位于 Library/Sounds/，扩展名为 .caf，时长严格裁剪至 (28.5, 29.1] 秒区间
        XCTAssertEqual(imported.fileURL.pathExtension.lowercased(), "caf")
        XCTAssertEqual(
            imported.fileURL.deletingLastPathComponent().standardizedFileURL,
            CustomRingtoneImporter.librarySoundsDirectoryURL.standardizedFileURL
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: imported.fileURL.path))
        XCTAssertLessThanOrEqual(imported.durationSeconds, 29.1)
        XCTAssertGreaterThan(imported.durationSeconds, 28.5)

        // 使用 AVAudioPlayer 二次校验实际落盘音频可解码播放且时长合规
        let verifyPlayer = try AVAudioPlayer(contentsOf: imported.fileURL)
        XCTAssertLessThanOrEqual(verifyPlayer.duration, 29.1)
        XCTAssertGreaterThan(verifyPlayer.duration, 28.5)

        // 验证 resolvePlayableURL 命中沙盒自定义铃声及内置预置铃声
        let resolvedCustom = CustomRingtoneImporter.resolvePlayableURL(for: imported.fileName)
        XCTAssertEqual(resolvedCustom?.standardizedFileURL, imported.fileURL.standardizedFileURL)
        XCTAssertNotNil(CustomRingtoneImporter.resolvePlayableURL(for: "黑白琴键.caf"))
    }

    // MARK: - 9. v3.0 开源 holiday-cn 远端 JSON 导入与自定义公历/农历假期合并联动测试

    func testOpenHolidayCN2028ImportAndCustomGregorianLunarHolidayMerge() throws {
        defer {
            HolidayCalendar.removeCachedHoliday(year: 2028)
            HolidayCalendar.updateActiveCustomHolidays([])
        }

        // 9.1 导入开源 holiday-cn 格式的 2028 年放假与调休补班 JSON
        let openHolidayCN2028 = """
        {
          "$schema": "https://raw.githubusercontent.com/NateScarlet/holiday-cn/master/schema.json",
          "year": 2028,
          "days": [
            { "name": "元旦", "date": "2028-01-01", "isOffDay": true },
            { "name": "元旦", "date": "2028-01-02", "isOffDay": true },
            { "name": "元旦", "date": "2028-01-03", "isOffDay": true },
            { "name": "春节前补班", "date": "2028-01-23", "isOffDay": false }
          ]
        }
        """.data(using: .utf8)!

        let parsed = try HolidayCalendar.importHolidayJSONData(openHolidayCN2028)
        XCTAssertEqual(parsed.year, 2028)
        XCTAssertEqual(parsed.count, 4)

        // 跨年查询：2027-12-31 响完后，法定工作日闹钟应自动跳过 2028-01-01~01-03 元旦假期，于 2028-01-04 周二响铃
        let workdayAlarm = AlarmItem(
            title: "2028跨年工作日",
            type: .standard,
            hour: 8,
            minute: 0,
            standardRepeat: .statutoryWorkday
        )
        let nextWork2028 = AlarmScheduleCalculator.nextFireDate(
            for: workdayAlarm,
            from: makeDate(2027, 12, 31, 9, 0),
            calendar: gregorian
        )
        XCTAssertEqual(HolidayCalendar.dateKey(for: nextWork2028!, calendar: gregorian), "2028-01-04")

        // 2028-01-23 (周日) 被 holiday-cn 标记为 isOffDay: false -> 补班闹钟必须触发
        let makeupAlarm = AlarmItem(
            title: "2028补班测试",
            type: .makeupWorkday,
            hour: 7,
            minute: 45
        )
        let jan23Makeup = AlarmScheduleCalculator.matchOnDay(
            alarm: makeupAlarm,
            day: makeDate(2028, 1, 23),
            overrides: [:],
            calendar: gregorian
        )
        XCTAssertTrue(jan23Makeup.matches)
        XCTAssertEqual(jan23Makeup.reason, "春节前补班")

        // 9.2 叠加用户自定义公历司庆假、自定义周六补班与自定义农历传统假
        let targetLunarCheckDay = makeDate(2028, 5, 26) // 周五工作日
        let lunarInfo = HolidayCalendar.lunarComponents(for: targetLunarCheckDay, timeZone: gregorian.timeZone)
        XCTAssertFalse(lunarInfo.isLeapMonth)

        let customItems: [CustomHolidayItem] = [
            CustomHolidayItem(
                name: "公司司庆假",
                isLunar: false,
                year: 2028,
                month: 6,
                day: 15, // 2028-06-15 周四
                repeatsAnnually: true,
                isWorkdayMakeup: false
            ),
            CustomHolidayItem(
                name: "年中冲刺补班",
                isLunar: false,
                year: 2028,
                month: 6,
                day: 17, // 2028-06-17 周六
                repeatsAnnually: false,
                isWorkdayMakeup: true
            ),
            CustomHolidayItem(
                name: "自定义农历地方假",
                isLunar: true,
                year: 2028,
                month: lunarInfo.month,
                day: lunarInfo.day,
                repeatsAnnually: true,
                isWorkdayMakeup: false
            )
        ]
        HolidayCalendar.updateActiveCustomHolidays(customItems)

        // 周四司庆假 -> 法定工作日闹钟自动跳过
        let companyDayCheck = AlarmScheduleCalculator.matchOnDay(
            alarm: workdayAlarm,
            day: makeDate(2028, 6, 15),
            overrides: [:],
            calendar: gregorian
        )
        XCTAssertFalse(companyDayCheck.matches)
        XCTAssertTrue(companyDayCheck.reason.contains("公司司庆假"))

        // 周六自定义补班 -> 补班闹钟与法定工作日闹钟均准确触发响铃
        let customMakeupOnWorkday = AlarmScheduleCalculator.matchOnDay(
            alarm: workdayAlarm,
            day: makeDate(2028, 6, 17),
            overrides: [:],
            calendar: gregorian
        )
        let customMakeupOnMakeupAlarm = AlarmScheduleCalculator.matchOnDay(
            alarm: makeupAlarm,
            day: makeDate(2028, 6, 17),
            overrides: [:],
            calendar: gregorian
        )
        XCTAssertTrue(customMakeupOnWorkday.matches)
        XCTAssertTrue(customMakeupOnMakeupAlarm.matches)

        // 自定义农历假日 -> 法定工作日闹钟自动跳过，且日历副标题正常解析无锁重入
        let lunarCustomCheck = AlarmScheduleCalculator.matchOnDay(
            alarm: workdayAlarm,
            day: targetLunarCheckDay,
            overrides: [:],
            calendar: gregorian
        )
        XCTAssertFalse(lunarCustomCheck.matches)
        XCTAssertEqual(HolidayCalendar.lunarShortSubtitle(for: targetLunarCheckDay, calendar: gregorian), "自定义农")
    }

    // MARK: - 10. v3.0 外部备份 JSON 导出与导入恢复往返一致性测试

    @MainActor
    func testExternalBackupJSONExportAndImportRoundTrip() throws {
        defer {
            HolidayCalendar.updateActiveCustomHolidays([])
        }

        let sourceStore = AlarmStore(loadFromDisk: false)
        sourceStore.settings.skipTypePickerOnAdd = true
        sourceStore.settings.lastSelectedAlarmType = .shift
        sourceStore.settings.weekStartsOnMonday = true
        sourceStore.settings.fontScale = 1.10
        sourceStore.settings.appearance = .dark
        sourceStore.settings.defaultDisablePowerMode = true

        let shiftAlarm = AlarmItem(
            title: "三班倒核心排班",
            type: .shift,
            shiftCycleDays: 4,
            shiftStartDate: makeDate(2026, 11, 1),
            shiftSlots: ShiftPresetTemplate.threeShifts.generatedSlots,
            launchApp: .dingtalk
        )
        let annualAlarm = AlarmItem(
            title: "结婚纪念日",
            type: .annual,
            hour: 9,
            minute: 30,
            calendarMode: .gregorian,
            annualMonth: 10,
            annualDay: 18,
            startYear: 2020,
            advanceNotice: .threeDays
        )
        sourceStore.upsertAlarm(shiftAlarm)
        sourceStore.upsertAlarm(annualAlarm)
        sourceStore.setDayOverride(.leave, for: makeDate(2026, 12, 24))
        sourceStore.setDayOverride(.overtime, for: makeDate(2026, 12, 26))
        sourceStore.addCustomHoliday(CustomHolidayItem(
            name: "集团周年假",
            isLunar: false,
            year: 2026,
            month: 9,
            day: 9,
            repeatsAnnually: true,
            isWorkdayMakeup: false
        ))

        guard let exportedData = sourceStore.currentBackupData() else {
            XCTFail("导出备份二进制 JSON 失败")
            return
        }

        // 验证通过外部文件 URL (模拟「文件」App 导入) 完整恢复到全新 Store
        let tempBackupURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("OmniAlarm_TestExport_\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempBackupURL) }

        let transferDoc = BackupTransferDocument(jsonData: exportedData)
        XCTAssertEqual(transferDoc.jsonData, exportedData)
        try exportedData.write(to: tempBackupURL, options: .atomic)

        let restoredStore = AlarmStore(loadFromDisk: false)
        let restoredCount = try restoredStore.importExternalBackupFile(from: tempBackupURL)

        XCTAssertEqual(restoredCount, 2)
        XCTAssertEqual(restoredStore.alarms, sourceStore.alarms)
        XCTAssertEqual(restoredStore.dayOverrides, sourceStore.dayOverrides)
        XCTAssertEqual(restoredStore.customHolidays, sourceStore.customHolidays)
        XCTAssertEqual(restoredStore.settings, sourceStore.settings)
        XCTAssertTrue(restoredStore.settings.skipTypePickerOnAdd)
        XCTAssertEqual(restoredStore.settings.lastSelectedAlarmType, .shift)
    }

    // MARK: - 11. v3.0 单次闹钟响完自动关闭与周期闹钟保持启用测试

    @MainActor
    func testSingleShotAlarmAutoDisablesOnStopWhilePeriodicRemainsEnabled() {
        let store = AlarmStore(loadFromDisk: false)

        let standardOnce = AlarmItem(
            title: "单次午休提醒",
            type: .standard,
            hour: 13,
            minute: 15,
            isEnabled: true,
            standardRepeat: .never
        )
        let specificOnce = AlarmItem(
            title: "抢票指定日期闹钟",
            type: .specificDate,
            hour: 10,
            minute: 0,
            isEnabled: true,
            specificDate: makeDate(2026, 12, 12, 10, 0)
        )
        let shiftPeriodic = AlarmItem(
            title: "两班倒周期闹钟",
            type: .shift,
            isEnabled: true,
            shiftCycleDays: 4,
            shiftSlots: ShiftPresetTemplate.twoShifts.generatedSlots
        )
        let dailyPeriodic = AlarmItem(
            title: "每日晨起闹钟",
            type: .standard,
            hour: 7,
            minute: 0,
            isEnabled: true,
            standardRepeat: .daily
        )

        store.upsertAlarm(standardOnce)
        store.upsertAlarm(specificOnce)
        store.upsertAlarm(shiftPeriodic)
        store.upsertAlarm(dailyPeriodic)

        // 依次触发关闭回调
        store.handleAlarmStopped(alarmIDString: standardOnce.id.uuidString)
        store.handleAlarmStopped(alarmIDString: specificOnce.id.uuidString)
        store.handleAlarmStopped(alarmIDString: shiftPeriodic.id.uuidString)
        store.handleAlarmStopped(alarmIDString: dailyPeriodic.id.uuidString)

        let afterStandardOnce = store.alarms.first(where: { $0.id == standardOnce.id })!
        let afterSpecificOnce = store.alarms.first(where: { $0.id == specificOnce.id })!
        let afterShiftPeriodic = store.alarms.first(where: { $0.id == shiftPeriodic.id })!
        let afterDailyPeriodic = store.alarms.first(where: { $0.id == dailyPeriodic.id })!

        XCTAssertFalse(afterStandardOnce.isEnabled, "普通闹钟(永不)响完关闭后必须自动置为 isEnabled = false")
        XCTAssertFalse(afterSpecificOnce.isEnabled, "指定日期闹钟响完关闭后必须自动置为 isEnabled = false")
        XCTAssertTrue(afterShiftPeriodic.isEnabled, "轮班周期闹钟响完关闭后必须保持 isEnabled = true")
        XCTAssertTrue(afterDailyPeriodic.isEnabled, "每日重复闹钟响完关闭后必须保持 isEnabled = true")
    }

    // MARK: - 12. v3.0 桌面/锁屏小组件快照桥接读写一致性测试

    func testSharedWidgetBridgeSnapshotRoundTripConsistency() {
        let previousSnapshot = SharedWidgetBridge.loadSnapshot()
        defer {
            SharedWidgetBridge.saveSnapshot(previousSnapshot)
        }

        let fireDate = Date().addingTimeInterval(7384.567)
        let updatedAt = Date()
        let expectedSnapshot = WidgetAlarmSnapshot(
            nextAlarmTitle: "两班倒 · 早班唤醒",
            nextAlarmTimeText: "08:00",
            nextAlarmFireDate: fireDate,
            nextAlarmReason: "轮班第 1 天",
            activeAlarmCount: 5,
            todayBadgeText: "班",
            todayLunarText: "农历十月廿二",
            updatedAt: updatedAt
        )

        SharedWidgetBridge.saveSnapshot(expectedSnapshot)
        let loadedSnapshot = SharedWidgetBridge.loadSnapshot()

        XCTAssertEqual(loadedSnapshot, expectedSnapshot)
    }

    // MARK: - 13. 月度月末收敛 (31日 -> 28/29/30日) 与提前天数偏移测试

    func testMonthlyEndOfMonthClampingAndAdvanceNotice() {
        // 每月 31 日还款提醒，设置提前 1 天通知：
        // 在 2027 年 2 月 (平年 28 天)：目标日收敛为 2027-02-28，提前 1 天应在 2027-02-27 响铃！
        // 在 2028 年 2 月 (闰年 29 天)：目标日收敛为 2028-02-29，提前 1 天应在 2028-02-28 响铃！
        let monthly31Advance1 = AlarmItem(
            title: "月末信用卡还款",
            type: .monthly,
            hour: 10,
            minute: 0,
            calendarMode: .gregorian,
            monthDay: 31,
            advanceNotice: .oneDay
        )

        let fireFeb2027 = AlarmScheduleCalculator.nextFireDate(
            for: monthly31Advance1,
            from: makeDate(2027, 2, 1, 9, 0),
            calendar: gregorian
        )
        XCTAssertEqual(HolidayCalendar.dateKey(for: fireFeb2027!, calendar: gregorian), "2027-02-27")

        let fireFeb2028 = AlarmScheduleCalculator.nextFireDate(
            for: monthly31Advance1,
            from: makeDate(2028, 2, 1, 9, 0),
            calendar: gregorian
        )
        XCTAssertEqual(HolidayCalendar.dateKey(for: fireFeb2028!, calendar: gregorian), "2028-02-28")
    }

    // MARK: - 14. 快捷提醒生成首页临时闹钟、备份手动删除及 41 条转换文件导入测试

    @MainActor
    func testQuickTimerGeneratesHomeTemporaryAlarmAndBackupDeletionWorks() throws {
        let store = AlarmStore(loadFromDisk: false)
        XCTAssertTrue(store.alarms.isEmpty)

        // 14.1 点击快捷预设卡片 -> 立即在首页 alarms 列表生成一条具体时间的临时闹钟
        let preset = store.quickTimers[0]
        store.toggleQuickTimer(preset)
        XCTAssertEqual(store.alarms.count, 1)
        XCTAssertEqual(store.alarms[0].title, preset.title)
        XCTAssertEqual(store.alarms[0].type, .specificDate)
        XCTAssertTrue(store.alarms[0].isEnabled)

        // 再次点击取消 -> 同步移除该临时闹钟
        store.toggleQuickTimer(preset)
        XCTAssertTrue(store.alarms.isEmpty)

        // 14.2 自定义快速倒计时 -> 生成首页临时闹钟
        let customTemp = store.startCustomQuickAlarm(title: "会议提醒", minutes: 15)
        XCTAssertEqual(store.alarms.count, 1)
        XCTAssertEqual(store.alarms[0].id, customTemp.id)

        // 14.3 备份快照手动删除与批量清理
        store.createManualBackupSnapshot()
        store.createManualBackupSnapshot()
        store.refreshBackupList()
        XCTAssertGreaterThanOrEqual(store.backupRecords.count, 2)

        let firstRecord = store.backupRecords[0]
        let countBeforeDelete = store.backupRecords.count
        store.deleteBackupRecord(firstRecord)
        XCTAssertEqual(store.backupRecords.count, countBeforeDelete - 1)

        store.clearOldBackupsKeepingLatest()
        XCTAssertEqual(store.backupRecords.count, 1)

        // 14.4 验证导出 JSON 数据可 100% 无损导入恢复
        if let exportedData = store.currentBackupData() {
            let tempFile = FileManager.default.temporaryDirectory.appendingPathComponent("omni_roundtrip_test_\(UUID().uuidString).json")
            defer { try? FileManager.default.removeItem(at: tempFile) }
            try exportedData.write(to: tempFile)
            let importedCount = try store.importExternalBackupFile(from: tempFile)
            XCTAssertEqual(importedCount, 1)
            XCTAssertEqual(store.alarms.count, 1)
        }
    }

    func testAlarmKitAlertSoundPreservesCAFExtensionAndFallsBackCleanly() {
        XCTAssertNil(AlarmKitEngine.resolvedAlertSoundFileName(for: AlarmItem.systemDefaultSoundName))
        XCTAssertNil(AlarmKitEngine.resolvedAlertSoundFileName(for: ""))
        XCTAssertNil(AlarmKitEngine.resolvedAlertSoundFileName(for: "non_existent_tone.caf"))
        XCTAssertEqual(AlarmKitEngine.resolvedAlertSoundFileName(for: "黑白琴键.caf"), "黑白琴键.caf")
        XCTAssertEqual(AlarmKitEngine.resolvedAlertSoundFileName(for: "黑白琴键"), "黑白琴键.caf")
        XCTAssertEqual(AlarmKitEngine.resolvedAlertSoundFileName(for: "急促雷达强醒.caf"), "急促雷达强醒.caf")
        XCTAssertEqual(AlarmKitEngine.resolvedAlertSoundFileName(for: "强力唤醒.caf"), "强力唤醒.caf")
        XCTAssertEqual(AlarmKitEngine.resolvedAlertSoundFileName(for: "清晨晨曦.caf"), "清晨晨曦.caf")
        XCTAssertEqual(AlarmKitEngine.resolvedAlertSoundFileName(for: "元气铃音.caf"), "元气铃音.caf")
        XCTAssertEqual(AlarmItem.builtInSounds.count, 6)
    }

    @MainActor
    func testNativeOKBackup02DetectionAndBOMJSONImportSupport() throws {
        let store = AlarmStore(loadFromDisk: false)
        store.upsertAlarm(AlarmItem(title: "早班提醒", type: .standard, hour: 7, minute: 30, isEnabled: true))
        let raw = try XCTUnwrap(store.currentBackupData())

        var withBOM = Data([0xEF, 0xBB, 0xBF])
        withBOM.append(raw)
        let bomCount = try store.importExternalBackupData(withBOM)
        XCTAssertEqual(bomCount, 1)
        XCTAssertEqual(store.alarms.first?.title, "早班提醒")

        let fakeOKHeader = Data("OKBKUP02".utf8) + Data([0x01, 0x02, 0x03])
        XCTAssertTrue(OKBackupImporter.isOKBackupData(fakeOKHeader))
        XCTAssertFalse(OKBackupImporter.isOKBackupData(raw))
        XCTAssertThrowsError(try OKBackupImporter.parse(data: fakeOKHeader))
    }
}
