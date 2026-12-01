import Foundation
import SwiftUI
import Observation
import LocalAuthentication
import UIKit

@MainActor
@Observable
final class AlarmStore {
    var alarms: [AlarmItem] = []
    var dayOverrides: [String: DayOverrideType] = [:]
    var customHolidays: [CustomHolidayItem] = []
    var settings: AppSettings = AppSettings()
    var quickTimers: [QuickTimerItem] = [
        QuickTimerItem(title: "午间小憩", icon: "bed.double.fill", durationMinutes: 20),
        QuickTimerItem(title: "番茄专注", icon: "timer", durationMinutes: 25),
        QuickTimerItem(title: "活力快充", icon: "bolt.heart.fill", durationMinutes: 15),
        QuickTimerItem(title: "深度午睡", icon: "moon.stars.fill", durationMinutes: 45)
    ]
    var backupRecords: [LocalBackupFileInfo] = []
    var customRingtones: [CustomRingtoneFile] = []
    var holidayDataVersion: String = HolidayCalendar.currentDataVersion
    var isLockedByBiometrics: Bool = false
    var toastMessage: String? = nil
    var fullScreenRingingAlarm: AlarmItem? = nil
    var registeredQueueCount: Int = 0

    @ObservationIgnored private var backupSequenceCounter: Int = 0
    @ObservationIgnored private let fileManager = FileManager.default
    @ObservationIgnored private let isolatedRootURL: URL?
    @ObservationIgnored nonisolated(unsafe) private var stopObserverToken: NSObjectProtocol?
    @ObservationIgnored nonisolated(unsafe) private var alertObserverToken: NSObjectProtocol?

    @ObservationIgnored private let encoder: JSONEncoder = {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .deferredToDate
        return enc
    }()
    @ObservationIgnored private let decoder: JSONDecoder = {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            if let interval = try? container.decode(Double.self) {
                return Date(timeIntervalSinceReferenceDate: interval)
            }
            let str = try container.decode(String.self)
            let fracFmt = ISO8601DateFormatter()
            fracFmt.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let d = fracFmt.date(from: str) ?? ISO8601DateFormatter().date(from: str) {
                return d
            }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid date format: \(str)")
        }
        return dec
    }()

    private var stateFileURL: URL {
        if let isolatedRootURL {
            try? fileManager.createDirectory(at: isolatedRootURL, withIntermediateDirectories: true)
            return isolatedRootURL.appendingPathComponent("omni_alarm_state.json")
        }
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("OmniAlarm", isDirectory: true)
        try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("omni_alarm_state.json")
    }

    var autoBackupDirectoryURL: URL {
        if let isolatedRootURL {
            let dir = isolatedRootURL.appendingPathComponent("AutoBackups", isDirectory: true)
            try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
            return dir
        }
        let docs = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first!
        let dir = docs.appendingPathComponent("AutoBackups", isDirectory: true)
        try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    init(loadFromDisk: Bool = true) {
        if loadFromDisk {
            self.isolatedRootURL = nil
            loadStateOrSeedDemo()
            HolidayCalendar.updateActiveCustomHolidays(customHolidays)
            refreshBackupList()
            refreshCustomRingtones()
            syncWidgetSnapshot()
            if settings.biometricLockEnabled {
                isLockedByBiometrics = true
            }
        } else {
            self.isolatedRootURL = fileManager.temporaryDirectory
                .appendingPathComponent("OmniAlarmStoreIsolated_\(UUID().uuidString)", isDirectory: true)
        }
        observeIntentNotifications()
    }

    deinit {
        if let stopObserverToken {
            NotificationCenter.default.removeObserver(stopObserverToken)
        }
        if let alertObserverToken {
            NotificationCenter.default.removeObserver(alertObserverToken)
        }
        if let isolatedRootURL {
            try? FileManager.default.removeItem(at: isolatedRootURL)
        }
    }

    private func observeIntentNotifications() {
        stopObserverToken = NotificationCenter.default.addObserver(
            forName: .omniAlarmDidStopFromIntent,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let idStr = note.userInfo?["alarmID"] as? String ?? ""
            Task { @MainActor in
                self?.handleAlarmStopped(alarmIDString: idStr)
            }
        }

        alertObserverToken = NotificationCenter.default.addObserver(
            forName: .omniAlarmDidAlertInForeground,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let idStr = note.userInfo?["alarmID"] as? String ?? ""
            Task { @MainActor in
                if let uuid = UUID(uuidString: idStr),
                   let matched = self?.alarms.first(where: { $0.id == uuid }) {
                    self?.presentFullScreenRinging(matched)
                }
            }
        }

        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
            AlarmKitEngine.shared.startObservingAlarmKitAlerts { [weak self] alertingSlotID in
                guard let self else { return }
                if let matched = self.alarms.first(where: {
                    AlarmKitEngine.shared.matchesSlotID(alertingSlotID, logicalAlarmID: $0.id)
                }) {
                    self.presentFullScreenRinging(matched)
                }
            }
        }
    }

    func handleAlarmStopped(alarmIDString: String, allowURLOpen: Bool = true) {
        guard let uuid = UUID(uuidString: alarmIDString),
              let idx = alarms.firstIndex(where: { $0.id == uuid }) else { return }

        let alarm = alarms[idx]
        if (alarm.type == .standard && alarm.standardRepeat == .never) || alarm.type == .specificDate {
            alarms[idx].isEnabled = false
        }
        persistAndSync(createBackupSnapshot: false)

        if allowURLOpen,
           let scheme = alarm.launchApp.urlScheme,
           let url = URL(string: scheme),
           UIApplication.shared.applicationState == .active {
            UIApplication.shared.open(url)
        }
    }

    private func reconcilePendingExtensionStops() {
        let pendingIDs = SharedAlarmIntentBridge.drainPendingStopIDs()
        guard !pendingIDs.isEmpty else { return }
        for idStr in pendingIDs {
            handleAlarmStopped(alarmIDString: idStr, allowURLOpen: false)
        }
    }

    /// 冷启动及每次解锁亮屏切回前台（scenePhase == .active）时主动核查是否有正在响铃的 AlarmKit 闹钟，0延迟弹出大屏
    func checkAndPresentActiveAlertingAlarm() {
        reconcilePendingExtensionStops()
        guard fullScreenRingingAlarm == nil else { return }
        if let alertingSlotID = AlarmKitEngine.shared.currentAlertingSlotID() {
            if let matched = alarms.first(where: {
                AlarmKitEngine.shared.matchesSlotID(alertingSlotID, logicalAlarmID: $0.id)
            }) {
                presentFullScreenRinging(matched)
            } else {
                // 可能是 5 秒静音实测倒计时触发
                let testItem = AlarmItem(
                    id: alertingSlotID,
                    title: "静音穿透强震实测",
                    type: .standard,
                    soundName: "急促雷达强醒.caf",
                    snoozeMinutes: 0,
                    useAlarmKit: true
                )
                presentFullScreenRinging(testItem)
            }
        }
    }

    // MARK: - Sorted Alarms & Next Pair

    var displayedAlarms: [AlarmItem] {
        if settings.sortByRingTime {
            let now = Date()
            return alarms.sorted { a, b in
                let nextA = AlarmScheduleCalculator.nextFireDate(for: a, from: now, overrides: dayOverrides)
                let nextB = AlarmScheduleCalculator.nextFireDate(for: b, from: now, overrides: dayOverrides)
                switch (nextA, nextB) {
                case let (da?, db?):
                    return da < db
                case (_?, nil):
                    return true
                case (nil, _?):
                    return false
                case (nil, nil):
                    return (a.hour * 60 + a.minute) < (b.hour * 60 + b.minute)
                }
            }
        } else {
            return alarms.sorted { $0.updatedAt > $1.updatedAt }
        }
    }

    var nextUpcomingAlarmPair: (alarm: AlarmItem, fireDate: Date, reason: String)? {
        let now = Date()
        var best: (AlarmItem, Date, String)?
        for alarm in alarms where alarm.isEnabled && !alarm.isPaused {
            if let occ = AlarmScheduleCalculator.nextOccurrences(for: alarm, from: now, count: 1, overrides: dayOverrides).first {
                if best == nil || occ.fireDate < best!.1 {
                    best = (alarm, occ.fireDate, occ.reason)
                }
            }
        }
        return best
    }

    // MARK: - Alarm CRUD & Smart Actions

    func upsertAlarm(_ item: AlarmItem) {
        var updated = item
        updated.updatedAt = Date()
        updated.skipNextOccurrence = false

        if let idx = alarms.firstIndex(where: { $0.id == updated.id }) {
            alarms[idx] = updated
        } else {
            alarms.insert(updated, at: 0)
        }
        persistAndSync(createBackupSnapshot: true)
        showToast("已保存「\(updated.displayTitle)」并自动备份至本地")
    }

    func deleteAlarm(id: UUID) {
        alarms.removeAll { $0.id == id }
        persistAndSync(createBackupSnapshot: true)
        showToast("已删除闹钟")
    }

    func duplicateAlarm(_ source: AlarmItem) {
        var copy = source
        copy.id = UUID()
        copy.isEnabled = true
        copy.isPaused = false
        copy.skipNextOccurrence = false
        copy.updatedAt = Date()
        alarms.insert(copy, at: 0)
        persistAndSync(createBackupSnapshot: true)
        showToast("已复制闹钟「\(copy.displayTitle)」")
    }

    func deleteAllDisabledAlarms() {
        let removedCount = alarms.filter { !$0.isEnabled }.count
        guard removedCount > 0 else { return }
        alarms.removeAll { !$0.isEnabled }
        persistAndSync(createBackupSnapshot: true)
        showToast("已清空 \(removedCount) 个已关闭闹钟")
    }

    func toggleAlarmEnabled(id: UUID) {
        guard let idx = alarms.firstIndex(where: { $0.id == id }) else { return }
        alarms[idx].isEnabled.toggle()
        alarms[idx].skipNextOccurrence = false
        if !alarms[idx].isEnabled {
            alarms[idx].isPaused = false
        }
        alarms[idx].updatedAt = Date()
        persistAndSync(createBackupSnapshot: true)
    }

    func toggleSkipNext(id: UUID) {
        guard let idx = alarms.firstIndex(where: { $0.id == id }) else { return }
        alarms[idx].skipNextOccurrence.toggle()
        let skipped = alarms[idx].skipNextOccurrence
        persistAndSync(createBackupSnapshot: false)
        showToast(skipped ? "已跳过下次响铃，将在下下个周期自动恢复" : "已恢复最近一次响铃")
    }

    func togglePauseAlarm(id: UUID) {
        guard settings.allowAlarmPause, let idx = alarms.firstIndex(where: { $0.id == id }) else { return }
        alarms[idx].isPaused.toggle()
        let paused = alarms[idx].isPaused
        persistAndSync(createBackupSnapshot: false)
        showToast(paused ? "闹钟已暂停（不占用系统调度配额）" : "闹钟已恢复调度")
    }

    func toggleSingleDateSkip(alarmID: UUID, date: Date) {
        guard let idx = alarms.firstIndex(where: { $0.id == alarmID }) else { return }
        let key = HolidayCalendar.dateKey(for: date)
        if alarms[idx].skippedDateKeys.contains(key) {
            alarms[idx].skippedDateKeys.remove(key)
            showToast("已恢复 \(key) 当天响铃")
        } else {
            alarms[idx].skippedDateKeys.insert(key)
            showToast("已单独跳过 \(key) 当天的响铃")
        }
        persistAndSync(createBackupSnapshot: false)
    }

    // MARK: - Day Overrides & Custom Holidays & Remote Sync

    func setDayOverride(_ type: DayOverrideType?, for date: Date) {
        let key = HolidayCalendar.dateKey(for: date)
        if let type {
            dayOverrides[key] = type
            showToast("已将 \(key) 标记为「\(type.title)」")
        } else {
            dayOverrides.removeValue(forKey: key)
            showToast("已清除 \(key) 的自定义排班标记")
        }
        persistAndSync(createBackupSnapshot: true)
    }

    func addCustomHoliday(_ item: CustomHolidayItem) {
        customHolidays.append(item)
        HolidayCalendar.updateActiveCustomHolidays(customHolidays)
        persistAndSync(createBackupSnapshot: true)
        showToast("已添加自定义日程：\(item.name)")
    }

    func deleteCustomHoliday(id: UUID) {
        customHolidays.removeAll { $0.id == id }
        HolidayCalendar.updateActiveCustomHolidays(customHolidays)
        persistAndSync(createBackupSnapshot: true)
        showToast("已删除自定义节假日")
    }

    func syncHolidaysOnline() async -> String {
        let curYear = Calendar.current.component(.year, from: Date())
        let targetYears = [curYear, curYear + 1]
        let result = await HolidayCalendar.syncFromRemote(
            baseURLString: settings.remoteHolidayBaseURL,
            years: targetYears
        )
        if !result.syncedYears.isEmpty {
            let yearsText = result.syncedYears.map(String.init).joined(separator: "/")
            holidayDataVersion = "\(yearsText) 在线同步版 (\(result.totalEntries) 条记录)"
            persistAndSync(createBackupSnapshot: false)
            return "已成功从远端同步 \(yearsText) 年共 \(result.totalEntries) 条放假调休安排。"
        } else {
            HolidayCalendar.reloadCachedHolidays()
            persistAndSync(createBackupSnapshot: false)
            return "当前离线或远端暂无更新，已校验本地预置 \(holidayDataVersion) 数据完整可用。"
        }
    }

    // MARK: - Custom Ringtone Management

    func refreshCustomRingtones() {
        customRingtones = CustomRingtoneImporter.listCustomRingtones()
    }

    func importCustomRingtone(from url: URL) throws -> CustomRingtoneFile {
        let imported = try CustomRingtoneImporter.importAndConvertAudio(from: url)
        refreshCustomRingtones()
        showToast("已导入铃声：\(imported.fileName) (\(String(format: "%.1f", imported.durationSeconds))秒)")
        return imported
    }

    func removeCustomRingtone(_ item: CustomRingtoneFile) {
        CustomRingtoneImporter.deleteCustomRingtone(fileName: item.fileName)
        for idx in alarms.indices where alarms[idx].soundName == item.fileName {
            alarms[idx].soundName = "黑白琴键.caf"
        }
        refreshCustomRingtones()
        persistAndSync(createBackupSnapshot: false)
        showToast("已删除自定义铃声 \(item.fileName)")
    }

    // MARK: - Quick Timers & Live Ringing (同步在首页生成临时闹钟)

    func toggleQuickTimer(_ timer: QuickTimerItem) {
        guard let idx = quickTimers.firstIndex(where: { $0.id == timer.id }) else { return }
        if quickTimers[idx].isRunning {
            AlarmKitEngine.shared.cancelQuickTimer(id: timer.id)
            if let linkedID = quickTimers[idx].linkedAlarmID {
                alarms.removeAll { $0.id == linkedID }
                persistAndSync(createBackupSnapshot: false)
            }
            quickTimers[idx].fireDate = nil
            quickTimers[idx].linkedAlarmID = nil
            showToast("已取消「\(timer.title)」临时闹钟")
        } else {
            let fireDate = Date().addingTimeInterval(TimeInterval(timer.durationMinutes * 60))
            let tempAlarm = buildTemporaryQuickAlarm(title: timer.title, fireDate: fireDate)
            quickTimers[idx].fireDate = fireDate
            quickTimers[idx].linkedAlarmID = tempAlarm.id
            alarms.insert(tempAlarm, at: 0)
            persistAndSync(createBackupSnapshot: false)
            showToast("已生成 \(timer.durationMinutes) 分钟「\(timer.title)」临时闹钟（首页可见倒计时）")
        }
    }

    @discardableResult
    func startCustomQuickAlarm(title: String, minutes: Int) -> AlarmItem {
        let clampedMins = max(1, minutes)
        let fireDate = Date().addingTimeInterval(TimeInterval(clampedMins * 60))
        let displayName = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "\(clampedMins)分钟临时提醒"
            : "\(clampedMins)分钟\(title)"
        let tempAlarm = buildTemporaryQuickAlarm(title: displayName, fireDate: fireDate)
        alarms.insert(tempAlarm, at: 0)
        persistAndSync(createBackupSnapshot: false)
        showToast("已生成临时闹钟「\(displayName)」并同步至首页")
        return tempAlarm
    }

    private func buildTemporaryQuickAlarm(title: String, fireDate: Date) -> AlarmItem {
        let comps = Calendar.current.dateComponents([.hour, .minute], from: fireDate)
        return AlarmItem(
            title: title,
            type: .specificDate,
            hour: comps.hour ?? 0,
            minute: comps.minute ?? 0,
            isEnabled: true,
            specificDate: fireDate,
            soundName: AlarmItem.systemDefaultSoundName,
            snoozeMinutes: 0,
            useAlarmKit: true
        )
    }

    func presentFullScreenRinging(_ alarm: AlarmItem) {
        fullScreenRingingAlarm = alarm
        AlarmKitEngine.shared.startFullScreenRingingAudio(for: alarm)
        AlarmKitEngine.shared.startContinuousVibration()
    }

    func dismissFullScreenRinging(openTargetApp: Bool) {
        let alarm = fullScreenRingingAlarm
        AlarmKitEngine.shared.stopAudioPreview()
        AlarmKitEngine.shared.stopContinuousVibration()
        fullScreenRingingAlarm = nil
        if let alarm {
            AlarmKitEngine.shared.stopSystemAlarmAndSlots(logicalAlarmID: alarm.id)
            handleAlarmStopped(alarmIDString: alarm.id.uuidString)
            if openTargetApp, let scheme = alarm.launchApp.urlScheme, let url = URL(string: scheme) {
                UIApplication.shared.open(url)
            }
        }
    }

    func snoozeFullScreenRinging() {
        guard let alarm = fullScreenRingingAlarm else { return }
        AlarmKitEngine.shared.stopAudioPreview()
        AlarmKitEngine.shared.stopContinuousVibration()
        fullScreenRingingAlarm = nil
        let mins = max(1, alarm.snoozeMinutes)
        let id = UUID()
        Task {
            _ = await AlarmKitEngine.shared.scheduleQuickTimer(
                id: id,
                title: "\(alarm.displayTitle) · 稍后提醒",
                durationSeconds: TimeInterval(mins * 60)
            )
            showToast("已推迟 \(mins) 分钟后再响")
        }
    }

    // MARK: - Persistence, External File Export/Import & Widget Sync

    func currentBackupData() -> Data? {
        let state = PersistedAppState(
            alarms: alarms,
            dayOverrides: dayOverrides,
            customHolidays: customHolidays,
            settings: settings,
            holidayDataVersion: holidayDataVersion,
            savedAt: Date()
        )
        return try? encoder.encode(state)
    }

    @discardableResult
    func importExternalBackupData(_ data: Data) throws -> Int {
        let cleanedData: Data
        if data.starts(with: [0xEF, 0xBB, 0xBF]) {
            cleanedData = data.dropFirst(3)
        } else {
            cleanedData = data
        }

        let restored: PersistedAppState
        if OKBackupImporter.isOKBackupData(cleanedData) {
            restored = try OKBackupImporter.parse(data: cleanedData)
        } else if let decodedState = try? decoder.decode(PersistedAppState.self, from: cleanedData) {
            restored = decodedState
        } else {
            // 兼容直接导入纯 [AlarmItem] 数组格式 JSON
            let alarmArray = try decoder.decode([AlarmItem].self, from: cleanedData)
            restored = PersistedAppState(
                alarms: alarmArray,
                dayOverrides: dayOverrides,
                customHolidays: customHolidays,
                settings: settings,
                holidayDataVersion: holidayDataVersion,
                savedAt: Date()
            )
        }

        self.alarms = restored.alarms
        self.dayOverrides = restored.dayOverrides
        self.customHolidays = restored.customHolidays
        self.settings = restored.settings
        self.holidayDataVersion = restored.holidayDataVersion
        HolidayCalendar.updateActiveCustomHolidays(customHolidays)
        persistAndSync(createBackupSnapshot: true)
        showToast("已成功导入恢复 \(restored.alarms.count) 个闹钟与全部排班配置")
        return restored.alarms.count
    }

    @discardableResult
    func importExternalBackupFile(from url: URL) throws -> Int {
        let data = try Self.readCoordinatedFileData(from: url)
        return try importExternalBackupData(data)
    }

    @discardableResult
    func importExternalBackupFileAsync(from url: URL) async throws -> Int {
        let data = try await Task.detached(priority: .userInitiated) {
            try Self.readCoordinatedFileData(from: url)
        }.value
        return try importExternalBackupData(data)
    }

    @discardableResult
    func importExternalBackupFromClipboard() throws -> Int {
        guard let raw = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty,
              let data = raw.data(using: .utf8) else {
            throw NSError(
                domain: "OmniAlarmBackup",
                code: 400,
                userInfo: [NSLocalizedDescriptionKey: "剪贴板中没有有效的 JSON 备份文本，请先复制整个 JSON 内容后再试。"]
            )
        }
        return try importExternalBackupData(data)
    }

    func listSharedDocumentsImportFiles() -> [URL] {
        guard let docs = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first else {
            return []
        }
        var results: [URL] = []
        let candidateDirs = [docs, docs.appendingPathComponent("Inbox", isDirectory: true)]
        for dir in candidateDirs {
            guard let urls = try? fileManager.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.contentModificationDateKey],
                options: [.skipsHiddenFiles]
            ) else { continue }
            for u in urls {
                let ext = u.pathExtension.lowercased()
                if ext == "json" || ext == "okbackup" {
                    results.append(u)
                }
            }
        }
        return results.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    nonisolated private static func readCoordinatedFileData(from url: URL) throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped { url.stopAccessingSecurityScopedResource() }
        }
        if let directData = try? Data(contentsOf: url), !directData.isEmpty {
            return directData
        }
        if FileManager.default.isUbiquitousItem(at: url) {
            try? FileManager.default.startDownloadingUbiquitousItem(at: url)
        }
        var coordError: NSError?
        var readResult: Result<Data, Error>?
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(readingItemAt: url, options: .withoutChanges, error: &coordError) { coordinatedURL in
            do {
                readResult = .success(try Data(contentsOf: coordinatedURL))
            } catch {
                readResult = .failure(error)
            }
        }
        if let coordError {
            throw coordError
        }
        switch readResult {
        case .success(let data):
            return data
        case .failure(let error):
            throw error
        case .none:
            return try Data(contentsOf: url)
        }
    }

    func persistAndSync(createBackupSnapshot: Bool) {
        HolidayCalendar.updateActiveCustomHolidays(customHolidays)
        if let data = currentBackupData() {
            try? data.write(to: stateFileURL, options: .atomic)
            if createBackupSnapshot && settings.autoLocalBackupEnabled {
                writeAutoBackupSnapshot(data: data)
            }
        }
        syncWidgetSnapshot()
        rescheduleRollingQueue()
    }

    func rescheduleRollingQueue() {
        syncWidgetSnapshot()
        let snapshotAlarms = alarms
        let snapshotOverrides = dayOverrides
        Task { @MainActor in
            await AlarmKitEngine.shared.syncAllAlarms(snapshotAlarms, overrides: snapshotOverrides)
            self.registeredQueueCount = AlarmKitEngine.shared.registeredNotificationRecords.count
        }
    }

    func syncWidgetSnapshot() {
        let today = Date()
        let nextPair = nextUpcomingAlarmPair
        let badge = HolidayCalendar.calendarBadge(for: today, overrides: dayOverrides)?.text
        let timeFormatter = DateFormatter()
        timeFormatter.dateFormat = "HH:mm"

        let snap = WidgetAlarmSnapshot(
            nextAlarmTitle: nextPair?.alarm.displayTitle,
            nextAlarmTimeText: nextPair.map { timeFormatter.string(from: $0.fireDate) },
            nextAlarmFireDate: nextPair?.fireDate,
            nextAlarmReason: nextPair?.reason,
            activeAlarmCount: alarms.filter { $0.isEnabled && !$0.isPaused }.count,
            todayBadgeText: badge,
            todayLunarText: HolidayCalendar.lunarFullDescription(for: today),
            updatedAt: today
        )
        SharedWidgetBridge.saveSnapshot(snap)
    }

    func createManualBackupSnapshot() {
        guard let data = currentBackupData() else { return }
        writeAutoBackupSnapshot(data: data, prefix: "ManualBackup")
        showToast("已手动创建本地备份快照")
    }

    private func writeAutoBackupSnapshot(data: Data, prefix: String = "AutoBackup") {
        backupSequenceCounter += 1
        let df = DateFormatter()
        df.dateFormat = "yyyyMMdd_HHmmss_SSS"
        let fileName = "\(prefix)_\(df.string(from: Date()))_\(backupSequenceCounter).json"
        let targetURL = autoBackupDirectoryURL.appendingPathComponent(fileName)
        try? data.write(to: targetURL, options: .atomic)
        pruneOldBackups(keepLatest: 15)
        refreshBackupList()
    }

    func restoreFromBackup(_ info: LocalBackupFileInfo) {
        guard let data = try? Data(contentsOf: info.fileURL),
              (try? importExternalBackupData(data)) != nil else {
            showToast("备份文件读取失败")
            return
        }
    }

    func deleteBackupRecord(_ info: LocalBackupFileInfo) {
        try? fileManager.removeItem(at: info.fileURL)
        refreshBackupList()
        showToast("已删除备份 \(info.fileName)")
    }

    func clearOldBackupsKeepingLatest() {
        refreshBackupList()
        guard backupRecords.count > 1 else {
            showToast("当前没有可清理的旧快照")
            return
        }
        let toRemove = Array(backupRecords.dropFirst())
        for item in toRemove {
            try? fileManager.removeItem(at: item.fileURL)
        }
        refreshBackupList()
        showToast("已清理 \(toRemove.count) 份历史快照")
    }

    func refreshBackupList() {
        guard let urls = try? fileManager.contentsOfDirectory(
            at: autoBackupDirectoryURL,
            includingPropertiesForKeys: [.contentModificationDateKey, .creationDateKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            backupRecords = []
            return
        }
        let files = urls.filter { $0.pathExtension == "json" }
        var items: [LocalBackupFileInfo] = []
        for url in files {
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .creationDateKey, .fileSizeKey])
            let created = values?.contentModificationDate ?? values?.creationDate ?? Date()
            let size = values?.fileSize ?? 0
            var count = 0
            if let data = try? Data(contentsOf: url),
               let decoded = try? decoder.decode(PersistedAppState.self, from: data) {
                count = decoded.alarms.count
            }
            items.append(LocalBackupFileInfo(
                fileName: url.lastPathComponent,
                createdAt: created,
                alarmCount: count,
                fileSizeBytes: size,
                fileURL: url
            ))
        }
        backupRecords = items.sorted {
            if $0.createdAt == $1.createdAt {
                return $0.fileName > $1.fileName
            }
            return $0.createdAt > $1.createdAt
        }
    }

    private func pruneOldBackups(keepLatest: Int) {
        refreshBackupList()
        if backupRecords.count > keepLatest {
            for extra in backupRecords.suffix(from: keepLatest) {
                try? fileManager.removeItem(at: extra.fileURL)
            }
        }
    }

    func unlockWithBiometrics() {
        let context = LAContext()
        var error: NSError?
        if context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) {
            context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "解锁全能闹钟") { success, _ in
                Task { @MainActor in
                    if success {
                        self.isLockedByBiometrics = false
                    }
                }
            }
        } else {
            isLockedByBiometrics = false
        }
    }

    func showToast(_ message: String) {
        toastMessage = message
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_300_000_000)
            if self.toastMessage == message {
                self.toastMessage = nil
            }
        }
    }

    private func loadStateOrSeedDemo() {
        if ProcessInfo.processInfo.arguments.contains("--reset-demo") {
            try? fileManager.removeItem(at: stateFileURL)
        }
        if let data = try? Data(contentsOf: stateFileURL),
           let loaded = try? decoder.decode(PersistedAppState.self, from: data) {
            self.alarms = loaded.alarms
            self.dayOverrides = loaded.dayOverrides
            self.customHolidays = loaded.customHolidays
            self.settings = loaded.settings
            self.holidayDataVersion = loaded.holidayDataVersion
            return
        }

        let cal = Calendar.current
        let todayStart = cal.startOfDay(for: Date())

        var shiftAlarm = AlarmItem(
            title: "主力轮班 · 早班唤醒",
            type: .shift,
            hour: 7,
            minute: 30,
            isEnabled: true,
            shiftCycleDays: 6,
            shiftStartDate: todayStart,
            shiftSlots: ShiftPresetTemplate.fourOnTwoOff.generatedSlots,
            soundName: "黑白琴键.caf",
            snoozeMinutes: 5,
            useAlarmKit: true,
            launchApp: .wecom
        )
        shiftAlarm.updatedAt = Date()

        let makeupAlarm = AlarmItem(
            title: "法定调休补班闹钟",
            type: .makeupWorkday,
            hour: 7,
            minute: 45,
            isEnabled: true,
            soundName: "清晨晨曦.caf",
            snoozeMinutes: 5,
            useAlarmKit: true
        )

        let monthlyCreditAlarm = AlarmItem(
            title: "信用卡账单还款",
            type: .monthly,
            hour: 10,
            minute: 0,
            isEnabled: true,
            calendarMode: .gregorian,
            monthDay: 30,
            advanceNotice: .oneDay,
            soundName: "强力唤醒.caf",
            snoozeMinutes: 0,
            useAlarmKit: false,
            powerMode: true,
            volume: 10.0,
            ringCount: 3,
            launchApp: .alipay
        )

        let workdayAlarm = AlarmItem(
            title: "智能工作日早起",
            type: .standard,
            hour: 8,
            minute: 0,
            isEnabled: true,
            standardRepeat: .statutoryWorkday,
            soundName: "黑白琴键.caf",
            snoozeMinutes: 5,
            useAlarmKit: true
        )

        let lunarAnnualAlarm = AlarmItem(
            title: "家人农历生日提醒",
            type: .annual,
            hour: 9,
            minute: 0,
            isEnabled: true,
            calendarMode: .lunar,
            annualMonth: 10,
            annualDay: 25,
            startYear: 1995,
            advanceNotice: .threeDays,
            soundName: "清晨晨曦.caf",
            snoozeMinutes: 10,
            useAlarmKit: true
        )

        self.alarms = [shiftAlarm, makeupAlarm, monthlyCreditAlarm, workdayAlarm, lunarAnnualAlarm]
        if ProcessInfo.processInfo.arguments.contains("--demo-badges") {
            self.dayOverrides = [
                "2026-11-23": .leave,
                "2026-11-28": .overtime
            ]
        }
        if ProcessInfo.processInfo.arguments.contains("--demo-countdown") {
            let soon = Date().addingTimeInterval(18 * 60 + 25)
            let comps = cal.dateComponents([.hour, .minute], from: soon)
            let soonAlarm = AlarmItem(
                title: "临近响铃倒计时演示",
                type: .standard,
                hour: comps.hour ?? 0,
                minute: comps.minute ?? 30,
                isEnabled: true,
                standardRepeat: .never,
                soundName: "急促雷达强醒.caf",
                snoozeMinutes: 0,
                useAlarmKit: true
            )
            let disabledSample = AlarmItem(
                title: "周末补觉备用闹钟",
                type: .specificDate,
                hour: 22,
                minute: 45,
                isEnabled: false,
                soundName: "黑白琴键.caf"
            )
            self.alarms.insert(soonAlarm, at: 0)
            self.alarms.append(disabledSample)
        }
        persistAndSync(createBackupSnapshot: true)
    }
}
