import Foundation
import SwiftUI
import AlarmKit
import ActivityKit
import AppIntents
import UserNotifications
import AVFoundation
import AudioToolbox
import CoreHaptics
import UIKit

struct PermissionDiagnosticReport: Equatable {
    var alarmKitStateText: String
    var alarmKitAuthorized: Bool
    var notificationAuthorized: Bool
    var criticalAlertsSupported: Bool
    var systemScheduledAlarmKitCount: Int
    var rollingNotificationQueueCount: Int
    var lastAlarmKitError: String?
}

@MainActor
final class AlarmKitEngine: NSObject, UNUserNotificationCenterDelegate {
    static let shared = AlarmKitEngine()

    nonisolated static let maxNotificationQueueSlots: Int = 60
    /// 全局 AlarmKit 动态 `.fixed` 槽位预算，避免 41 个闹钟场景触发 `AlarmError.maximumLimitReached` 导致静默降级
    nonisolated static let maxGlobalAlarmKitFixedSlots: Int = 20
    nonisolated static let notificationCategoryID = "OMNI_ALARM_ACTIONS"
    nonisolated static let actionSnooze5MinID = "ACTION_SNOOZE_5M"
    nonisolated static let actionStopAlarmID = "ACTION_STOP_ALARM"

    private var audioPlayer: AVAudioPlayer?
    private var hapticEngine: CHHapticEngine?
    private var hapticLoopPlayer: CHHapticAdvancedPatternPlayer?
    private var isVibratingContinuously: Bool = false
    private var isFullScreenRingingActive: Bool = false
    private var activeRingingSoundName: String = AlarmItem.systemDefaultSoundName
    private var activeRingingVolume: Double = 10.0
    private var alarmUpdatesTask: Task<Void, Never>?
    private var interruptionObserver: NSObjectProtocol?

    private(set) var scheduledAlarmKitIDs: Set<UUID> = []
    private(set) var registeredNotificationRecords: [RemindNotificationRecord] = []
    private(set) var lastAlarmKitError: String? = nil

    override private init() {
        super.init()
        configureNotificationCategories()
        observeAudioInterruptions()
    }

    // MARK: - Cold-Start & Foreground Active Alerting Check + Stream Observer

    func currentAlertingSlotID() -> UUID? {
        guard let systemAlarms = try? AlarmManager.shared.alarms else { return nil }
        return systemAlarms.first(where: { $0.state == .alerting })?.id
    }

    func startObservingAlarmKitAlerts(onAlertingSlotID: @escaping @MainActor (UUID) -> Void) {
        if let immediateID = currentAlertingSlotID() {
            onAlertingSlotID(immediateID)
        }
        guard alarmUpdatesTask == nil else { return }
        alarmUpdatesTask = Task {
            for await alarms in AlarmManager.shared.alarmUpdates {
                if Task.isCancelled { break }
                if let alerting = alarms.first(where: { $0.state == .alerting }) {
                    onAlertingSlotID(alerting.id)
                }
            }
        }
    }

    func stopSystemAlarmAndSlots(logicalAlarmID: UUID) {
        for slot in 0..<Self.maxGlobalAlarmKitFixedSlots {
            let slotID = deterministicSlotUUID(base: logicalAlarmID, slot: slot)
            try? AlarmManager.shared.stop(id: slotID)
            try? AlarmManager.shared.cancel(id: slotID)
        }
        try? AlarmManager.shared.stop(id: logicalAlarmID)
    }

    // MARK: - Non-Colliding CoreHaptics Hardware Loop (with AudioToolbox fallback)

    func startContinuousVibration() {
        guard !isVibratingContinuously else { return }
        isVibratingContinuously = true

        // 优先独占使用 CoreHaptics 连续+重锤复合波形，避免与 kSystemSoundID_Vibrate 互相抢占打断马达
        if startCoreHapticsAlarmLoop() {
            return
        }
        scheduleRecursiveSystemVibration()
    }

    func stopContinuousVibration() {
        isVibratingContinuously = false
        try? hapticLoopPlayer?.stop(atTime: CHHapticTimeImmediate)
        hapticLoopPlayer = nil
        hapticEngine?.stop()
        hapticEngine = nil
    }

    @discardableResult
    private func startCoreHapticsAlarmLoop() -> Bool {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return false }
        do {
            let engine = try CHHapticEngine()
            engine.playsHapticsOnly = true
            engine.isAutoShutdownEnabled = false
            engine.resetHandler = { [weak self] in
                Task { @MainActor in
                    guard let self, self.isVibratingContinuously else { return }
                    try? self.hapticEngine?.start()
                    try? self.hapticLoopPlayer?.start(atTime: CHHapticTimeImmediate)
                }
            }
            try engine.start()

            let fullIntensity = CHHapticEventParameter(parameterID: .hapticIntensity, value: 1.0)
            let highSharpness = CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.92)
            let crispSharpness = CHHapticEventParameter(parameterID: .hapticSharpness, value: 1.0)

            let continuousBuzz = CHHapticEvent(
                eventType: .hapticContinuous,
                parameters: [fullIntensity, highSharpness],
                relativeTime: 0.0,
                duration: 0.72
            )
            let kick1 = CHHapticEvent(eventType: .hapticTransient, parameters: [fullIntensity, crispSharpness], relativeTime: 0.0)
            let kick2 = CHHapticEvent(eventType: .hapticTransient, parameters: [fullIntensity, crispSharpness], relativeTime: 0.18)
            let kick3 = CHHapticEvent(eventType: .hapticTransient, parameters: [fullIntensity, crispSharpness], relativeTime: 0.36)
            let kick4 = CHHapticEvent(eventType: .hapticTransient, parameters: [fullIntensity, crispSharpness], relativeTime: 0.54)
            let cycleEnd = CHHapticEvent(
                eventType: .hapticTransient,
                parameters: [CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.1)],
                relativeTime: 0.95
            )

            let pattern = try CHHapticPattern(
                events: [continuousBuzz, kick1, kick2, kick3, kick4, cycleEnd],
                parameters: []
            )
            let player = try engine.makeAdvancedPlayer(with: pattern)
            player.loopEnabled = true
            try player.start(atTime: CHHapticTimeImmediate)

            self.hapticEngine = engine
            self.hapticLoopPlayer = player
            return true
        } catch {
            hapticEngine = nil
            hapticLoopPlayer = nil
            return false
        }
    }

    private func scheduleRecursiveSystemVibration() {
        guard isVibratingContinuously else { return }
        AudioServicesPlaySystemSoundWithCompletion(kSystemSoundID_Vibrate) { [weak self] in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) {
                guard let self, self.isVibratingContinuously else { return }
                self.scheduleRecursiveSystemVibration()
            }
        }
    }

    // MARK: - Audio Interruption Recovery & Full-Screen Infinite Ringing

    private func observeAudioInterruptions() {
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let typeVal = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            Task { @MainActor in
                guard let self, self.isFullScreenRingingActive else { return }
                if typeVal == AVAudioSession.InterruptionType.ended.rawValue {
                    self.playLoopingFullScreenSound(self.activeRingingSoundName, volume: self.activeRingingVolume)
                    if !self.isVibratingContinuously {
                        self.startContinuousVibration()
                    }
                }
            }
        }
    }

    func startFullScreenRingingAudio(for alarm: AlarmItem) {
        isFullScreenRingingActive = true
        activeRingingSoundName = alarm.soundName
        activeRingingVolume = alarm.volume
        playLoopingFullScreenSound(alarm.soundName, volume: alarm.volume)
    }

    private func playLoopingFullScreenSound(_ soundName: String, volume: Double) {
        audioPlayer?.stop()
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [])
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {}
        guard let url = CustomRingtoneImporter.resolvePlayableURL(for: soundName),
              let player = try? AVAudioPlayer(contentsOf: url) else { return }
        player.volume = Float(min(1.0, max(0.3, volume / 10.0)))
        player.numberOfLoops = -1
        player.prepareToPlay()
        player.play()
        self.audioPlayer = player
    }

    func previewSoundFile(_ soundName: String, volume: Double = 10.0, loopContinuously: Bool = false) {
        stopAudioPreview()
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [.duckOthers])
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {}
        guard let url = CustomRingtoneImporter.resolvePlayableURL(for: soundName),
              let player = try? AVAudioPlayer(contentsOf: url) else { return }
        player.volume = Float(min(1.0, max(0.1, volume / 10.0)))
        player.numberOfLoops = loopContinuously ? -1 : 0
        player.play()
        self.audioPlayer = player
    }

    func stopAudioPreview() {
        isFullScreenRingingActive = false
        audioPlayer?.stop()
        audioPlayer = nil
    }

    // MARK: - Permission Diagnostics & 5-Second Live Verification Test

    func runPermissionDiagnostics() async -> PermissionDiagnosticReport {
        _ = await requestPermissionsIfNeeded()
        let notifSettings = await UNUserNotificationCenter.current().notificationSettings()
        let notifOK = (notifSettings.authorizationStatus == .authorized || notifSettings.authorizationStatus == .provisional)
        let criticalOK = (notifSettings.criticalAlertSetting == .enabled)
        let akState = AlarmManager.shared.authorizationState
        let akCount = (try? AlarmManager.shared.alarms.count) ?? 0

        let stateLabel: String
        switch akState {
        case .authorized:
            stateLabel = "已授权（支持静音键与专注模式穿透响铃）"
        case .denied:
            stateLabel = "已拒绝（需前往系统设置开启「闹钟」权限）"
        case .notDetermined:
            stateLabel = "未决定（请在系统弹窗点击允许）"
        @unknown default:
            stateLabel = "未知状态"
        }

        return PermissionDiagnosticReport(
            alarmKitStateText: stateLabel,
            alarmKitAuthorized: akState == .authorized,
            notificationAuthorized: notifOK,
            criticalAlertsSupported: criticalOK,
            systemScheduledAlarmKitCount: akCount,
            rollingNotificationQueueCount: registeredNotificationRecords.count,
            lastAlarmKitError: lastAlarmKitError
        )
    }

    func scheduleFiveSecondSilentModeTest() async -> (viaAlarmKit: Bool, message: String) {
        _ = await requestPermissionsIfNeeded()
        let testID = UUID()
        // 5 秒静音穿透实测强制使用系统默认穿透铃声（AlertSound.default），确保 100% 不受自定义音频路径影响
        let result = await scheduleQuickTimer(
            id: testID,
            title: "静音穿透强震实测",
            durationSeconds: 5,
            soundName: AlarmItem.systemDefaultSoundName
        )
        if result {
            return (true, "已通过 iOS 26 AlarmKit 成功注册 5 秒倒计时！请立即拨动静音键并按锁屏键息屏；注意：请关闭手表镜像并调高「设置 → 声音与触感 → 铃声与提示音」及开启「静音模式下播放触感反馈」。")
        } else {
            let reason = lastAlarmKitError ?? "未授予 AlarmKit 系统权限"
            return (false, "AlarmKit 注册失败（\(reason)），已降级为本地通知（静音模式下不会响铃）。请确认真机已在「系统设置 → 全能闹钟 → 闹钟」开启权限。")
        }
    }

    // MARK: - Lock-Screen Notification Quick Actions

    private func configureNotificationCategories() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self

        let snoozeAction = UNNotificationAction(
            identifier: Self.actionSnooze5MinID,
            title: "稍后提醒 (5分钟)",
            options: []
        )
        let stopAction = UNNotificationAction(
            identifier: Self.actionStopAlarmID,
            title: "关闭闹钟",
            options: [.destructive]
        )
        let category = UNNotificationCategory(
            identifier: Self.notificationCategoryID,
            actions: [snoozeAction, stopAction],
            intentIdentifiers: [],
            options: [.customDismissAction]
        )
        center.setNotificationCategories([category])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        let alarmIDString = notification.request.content.userInfo["alarmID"] as? String ?? ""
        if !alarmIDString.isEmpty {
            Task { @MainActor in
                NotificationCenter.default.post(
                    name: .omniAlarmDidAlertInForeground,
                    object: nil,
                    userInfo: ["alarmID": alarmIDString]
                )
            }
        }
        completionHandler([.banner, .list, .sound])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let userInfo = response.notification.request.content.userInfo
        let alarmIDString = userInfo["alarmID"] as? String ?? ""
        let soundName = userInfo["soundName"] as? String ?? "黑白琴键.caf"
        let title = response.notification.request.content.title

        if response.actionIdentifier == Self.actionSnooze5MinID {
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = "稍后提醒时间到"
            content.sound = soundName == AlarmItem.systemDefaultSoundName
                ? .default
                : UNNotificationSound(named: UNNotificationSoundName(soundName))
            content.categoryIdentifier = Self.notificationCategoryID
            content.userInfo = userInfo
            if #available(iOS 15.0, *) {
                content.interruptionLevel = .timeSensitive
            }
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 5 * 60, repeats: false)
            let req = UNNotificationRequest(
                identifier: "reserved_snooze_\(UUID().uuidString)",
                content: content,
                trigger: trigger
            )
            center.add(req)
        } else if response.actionIdentifier == Self.actionStopAlarmID {
            Task { @MainActor in
                NotificationCenter.default.post(
                    name: .omniAlarmDidStopFromIntent,
                    object: nil,
                    userInfo: ["alarmID": alarmIDString]
                )
            }
        } else if response.actionIdentifier == UNNotificationDefaultActionIdentifier, !alarmIDString.isEmpty {
            Task { @MainActor in
                NotificationCenter.default.post(
                    name: .omniAlarmDidAlertInForeground,
                    object: nil,
                    userInfo: ["alarmID": alarmIDString]
                )
            }
        }
        completionHandler()
    }

    // MARK: - Authorization Summary

    var authorizationState: AlarmManager.AuthorizationState {
        AlarmManager.shared.authorizationState
    }

    var isPermissionDenied: Bool {
        AlarmManager.shared.authorizationState == .denied
    }

    var authorizationSummary: String {
        switch AlarmManager.shared.authorizationState {
        case .authorized:
            return "已授权 (静音与专注模式可正常响铃)"
        case .denied:
            return "已拒绝 (点击前往系统设置开启防漏响)"
        case .notDetermined:
            return "待授权 (首次保存自动申请)"
        @unknown default:
            return "系统就绪"
        }
    }

    func requestPermissionsIfNeeded() async -> Bool {
        var alarmKitOK = (AlarmManager.shared.authorizationState == .authorized)
        if AlarmManager.shared.authorizationState == .notDetermined {
            if let state = try? await AlarmManager.shared.requestAuthorization() {
                alarmKitOK = (state == .authorized)
            }
        }
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
        return alarmKitOK
    }

    // MARK: - Pure Deterministic Rolling 60-Slot Queue Builder

    nonisolated static func buildRollingNotificationQueue(
        alarms: [AlarmItem],
        overrides: [String: DayOverrideType],
        referenceDate: Date = Date(),
        maxSlots: Int = AlarmKitEngine.maxNotificationQueueSlots,
        includeAlarmKitFallback: Bool = false,
        calendar: Calendar = .current
    ) -> [(record: RemindNotificationRecord, alarm: AlarmItem, reason: String)] {
        var candidates: [(record: RemindNotificationRecord, alarm: AlarmItem, reason: String)] = []

        for alarm in alarms where alarm.isEnabled && !alarm.isPaused {
            guard !alarm.useAlarmKit || includeAlarmKitFallback else { continue }

            let occurrences = AlarmScheduleCalculator.nextOccurrences(
                for: alarm,
                from: referenceDate,
                count: 8,
                overrides: overrides,
                calendar: calendar
            )

            let burstCount: Int
            if alarm.continuousRing {
                burstCount = max(2, min(alarm.ringCount, 4))
            } else if alarm.powerMode {
                burstCount = max(1, min(alarm.ringCount, 3))
            } else {
                burstCount = 1
            }

            for occ in occurrences {
                for burst in 0..<burstCount {
                    let fireDate = occ.fireDate.addingTimeInterval(TimeInterval(burst * 30))
                    guard fireDate > referenceDate else { continue }
                    let reqID = "roll_\(alarm.id.uuidString)_\(Int(occ.fireDate.timeIntervalSince1970))_\(burst)"
                    let record = RemindNotificationRecord(
                        alarmId: alarm.id,
                        requestID: reqID,
                        fireDate: fireDate,
                        title: alarm.displayTitle
                    )
                    candidates.append((record, alarm, occ.reason))
                }
            }
        }

        candidates.sort { $0.record.fireDate < $1.record.fireDate }
        if candidates.count > maxSlots {
            return Array(candidates.prefix(maxSlots))
        }
        return candidates
    }

    // MARK: - Hybrid Dual-Track Sync with Global AlarmKit Slot Budget

    @discardableResult
    func syncAllAlarms(_ alarms: [AlarmItem], overrides: [String: DayOverrideType]) async -> Int {
        // 保留正在响铃中的系统槽位，避免用户亮屏切回前台触发同步时误掐断当前响铃
        let activeAlertingIDs = Set(
            ((try? AlarmManager.shared.alarms) ?? [])
                .filter { $0.state == .alerting }
                .map(\.id)
        )
        for oldID in scheduledAlarmKitIDs where !activeAlertingIDs.contains(oldID) {
            try? AlarmManager.shared.cancel(id: oldID)
        }
        scheduledAlarmKitIDs = activeAlertingIDs
        lastAlarmKitError = nil

        let previousReqIDs = registeredNotificationRecords.map(\.requestID)
        if !previousReqIDs.isEmpty {
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: previousReqIDs)
        }

        let isRunningTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        if !isRunningTests,
           !ProcessInfo.processInfo.arguments.contains("--suppress-auth-prompt"),
           AlarmManager.shared.authorizationState == .notDetermined {
            _ = try? await AlarmManager.shared.requestAuthorization()
        }

        var fallbackAlarmIDs: Set<UUID> = []

        // 1. 优先注册永久周循环闹钟（每个仅占 1 个 AlarmKit 槽位）
        var dynamicCandidates: [(alarm: AlarmItem, occ: ScheduledOccurrence, slotIndex: Int)] = []

        for alarm in alarms where alarm.isEnabled && !alarm.isPaused && alarm.useAlarmKit {
            if let relativeWeekdays = permanentRelativeWeekdays(for: alarm) {
                if activeAlertingIDs.contains(alarm.id) {
                    continue
                }
                let relSchedule = Alarm.Schedule.relative(
                    Alarm.Schedule.Relative(
                        time: Alarm.Schedule.Relative.Time(hour: alarm.hour, minute: alarm.minute),
                        repeats: .weekly(relativeWeekdays)
                    )
                )
                let ok = await registerSingleAlarmKitConfig(slotID: alarm.id, alarm: alarm, schedule: relSchedule)
                if !ok {
                    fallbackAlarmIDs.insert(alarm.id)
                }
            } else {
                let occs = AlarmScheduleCalculator.nextOccurrences(
                    for: alarm,
                    from: Date(),
                    count: 3,
                    overrides: overrides
                )
                for (idx, occ) in occs.enumerated() {
                    dynamicCandidates.append((alarm, occ, idx))
                }
            }
        }

        // 2. 对所有动态日期闹钟按 fireDate 全局升序截取前 20 个最临近槽位，防止导入41个闹钟时超系统上限
        dynamicCandidates.sort { $0.occ.fireDate < $1.occ.fireDate }
        let budgetedDynamic = Array(dynamicCandidates.prefix(Self.maxGlobalAlarmKitFixedSlots))

        for entry in budgetedDynamic {
            let slotID = deterministicSlotUUID(base: entry.alarm.id, slot: entry.slotIndex)
            if activeAlertingIDs.contains(slotID) {
                continue
            }
            let ok = await registerSingleAlarmKitConfig(
                slotID: slotID,
                alarm: entry.alarm,
                schedule: .fixed(entry.occ.fireDate)
            )
            if !ok {
                fallbackAlarmIDs.insert(entry.alarm.id)
            }
        }

        // 3. 本地通知滚动队列（非 AlarmKit 闹钟 + AlarmKit 未命中/降级兜底闹钟）
        let queueAlarms = alarms.map { item -> AlarmItem in
            if fallbackAlarmIDs.contains(item.id) {
                var copy = item
                copy.useAlarmKit = false
                return copy
            }
            return item
        }

        let croppedQueue = Self.buildRollingNotificationQueue(
            alarms: queueAlarms,
            overrides: overrides,
            referenceDate: Date(),
            maxSlots: Self.maxNotificationQueueSlots
        )

        var newlyRegistered: [RemindNotificationRecord] = []
        for entry in croppedQueue {
            await scheduleSingleNotification(
                identifier: entry.record.requestID,
                alarm: entry.alarm,
                fireDate: entry.record.fireDate,
                reason: entry.reason
            )
            newlyRegistered.append(entry.record)
        }
        self.registeredNotificationRecords = newlyRegistered
        return newlyRegistered.count
    }

    private func permanentRelativeWeekdays(for alarm: AlarmItem) -> [Locale.Weekday]? {
        guard alarm.type == .standard,
              !alarm.isCheckHoliday,
              !alarm.isCheckPlan,
              !alarm.skipNextOccurrence,
              alarm.skippedDateKeys.isEmpty else {
            return nil
        }
        switch alarm.standardRepeat {
        case .daily:
            return [.sunday, .monday, .tuesday, .wednesday, .thursday, .friday, .saturday]
        case .customWeekdays:
            let mapped = alarm.customWeekdays.sorted().compactMap { Self.mapLocaleWeekday($0) }
            return mapped.isEmpty ? nil : mapped
        default:
            return nil
        }
    }

    private static func mapLocaleWeekday(_ calendarWeekday: Int) -> Locale.Weekday? {
        switch calendarWeekday {
        case 1: return .sunday
        case 2: return .monday
        case 3: return .tuesday
        case 4: return .wednesday
        case 5: return .thursday
        case 6: return .friday
        case 7: return .saturday
        default: return nil
        }
    }

    /// 关键修复：AlertSound.named(_:) 必须传入含 `.caf` 扩展名的完整文件名；
    /// 若找不到对应音频文件或为系统默认音，则统一回退 `.default` 系统强闹铃。
    nonisolated static func resolvedAlertSoundFileName(for soundName: String) -> String? {
        let trimmed = soundName.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == AlarmItem.systemDefaultSoundName {
            return nil
        }
        let ext = (trimmed as NSString).pathExtension
        let normalizedName = ext.isEmpty ? "\(trimmed).caf" : trimmed
        guard CustomRingtoneImporter.resolvePlayableURL(for: normalizedName) != nil else {
            return nil
        }
        return normalizedName
    }

    private static func resolveAlarmKitAlertSound(for soundName: String) -> ActivityKit.AlertConfiguration.AlertSound {
        guard let fileName = resolvedAlertSoundFileName(for: soundName) else {
            return .default
        }
        return .named(fileName)
    }

    private func registerSingleAlarmKitConfig(
        slotID: UUID,
        alarm: AlarmItem,
        schedule: Alarm.Schedule
    ) async -> Bool {
        let secondaryBtn: AlarmButton? = alarm.snoozeMinutes > 0
            ? AlarmButton(
                text: LocalizedStringResource(stringLiteral: "稍后提醒(\(alarm.snoozeMinutes)分)"),
                textColor: .white,
                systemImageName: "zzz"
            )
            : nil

        let alertPresentation: AlarmPresentation.Alert
        if #available(iOS 26.1, *) {
            alertPresentation = AlarmPresentation.Alert(
                title: LocalizedStringResource(stringLiteral: alarm.displayTitle),
                secondaryButton: secondaryBtn,
                secondaryButtonBehavior: secondaryBtn != nil ? .countdown : nil
            )
        } else {
            let stopBtn = AlarmButton(
                text: LocalizedStringResource(stringLiteral: "关闭闹钟"),
                textColor: .white,
                systemImageName: "stop.circle.fill"
            )
            alertPresentation = AlarmPresentation.Alert(
                title: LocalizedStringResource(stringLiteral: alarm.displayTitle),
                stopButton: stopBtn,
                secondaryButton: secondaryBtn,
                secondaryButtonBehavior: secondaryBtn != nil ? .countdown : nil
            )
        }

        let presentation = AlarmPresentation(
            alert: alertPresentation,
            countdown: nil,
            paused: nil
        )

        let metadata = OmniAlarmMetadata(
            title: alarm.displayTitle,
            alarmTypeRaw: alarm.type.rawValue,
            launchScheme: alarm.launchApp.urlScheme
        )

        let attributes = AlarmAttributes<OmniAlarmMetadata>(
            presentation: presentation,
            metadata: metadata,
            tintColor: .blue
        )

        // 与原版 AlarmHelper 对齐：统一传 preAlert: 1.0 秒提前激活锁屏实时活动，推迟分钟 > 0 时附加 postAlert
        let postAlertDuration: TimeInterval? = alarm.snoozeMinutes > 0 ? TimeInterval(alarm.snoozeMinutes * 60) : nil
        let countdownDuration = Alarm.CountdownDuration(
            preAlert: 1.0,
            postAlert: postAlertDuration
        )

        let stopIntent = StopOmniAlarmIntent(
            alarmIDString: alarm.id.uuidString,
            slotIDString: slotID.uuidString,
            launchURLString: alarm.launchApp.urlScheme
        )
        let snoozeIntent: SnoozeOmniAlarmIntent? = alarm.snoozeMinutes > 0
            ? SnoozeOmniAlarmIntent(alarmIDString: alarm.id.uuidString, slotIDString: slotID.uuidString)
            : nil

        let primarySound = Self.resolveAlarmKitAlertSound(for: alarm.soundName)
        let config = AlarmManager.AlarmConfiguration<OmniAlarmMetadata>(
            countdownDuration: countdownDuration,
            schedule: schedule,
            attributes: attributes,
            stopIntent: stopIntent,
            secondaryIntent: snoozeIntent,
            sound: primarySound
        )

        do {
            _ = try await AlarmManager.shared.schedule(id: slotID, configuration: config)
            scheduledAlarmKitIDs.insert(slotID)
            return true
        } catch {
            // 若因自定义音频文件名问题失败，立即以 `.default` 系统强闹铃重试一次
            if primarySound != .default {
                let defaultConfig = AlarmManager.AlarmConfiguration<OmniAlarmMetadata>(
                    countdownDuration: countdownDuration,
                    schedule: schedule,
                    attributes: attributes,
                    stopIntent: stopIntent,
                    secondaryIntent: snoozeIntent,
                    sound: .default
                )
                do {
                    _ = try await AlarmManager.shared.schedule(id: slotID, configuration: defaultConfig)
                    scheduledAlarmKitIDs.insert(slotID)
                    return true
                } catch let retryErr {
                    self.lastAlarmKitError = retryErr.localizedDescription
                    return false
                }
            }
            self.lastAlarmKitError = error.localizedDescription
            return false
        }
    }

    func scheduleQuickTimer(
        id: UUID,
        title: String,
        durationSeconds: TimeInterval,
        soundName: String = AlarmItem.systemDefaultSoundName
    ) async -> Bool {
        let isRunningTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        if !isRunningTests,
           !ProcessInfo.processInfo.arguments.contains("--suppress-auth-prompt"),
           AlarmManager.shared.authorizationState == .notDetermined {
            _ = try? await AlarmManager.shared.requestAuthorization()
        }

        let alertPresentation: AlarmPresentation.Alert
        if #available(iOS 26.1, *) {
            alertPresentation = AlarmPresentation.Alert(
                title: LocalizedStringResource(stringLiteral: title)
            )
        } else {
            let stopBtn = AlarmButton(
                text: LocalizedStringResource(stringLiteral: "完成"),
                textColor: .white,
                systemImageName: "checkmark.circle.fill"
            )
            alertPresentation = AlarmPresentation.Alert(
                title: LocalizedStringResource(stringLiteral: title),
                stopButton: stopBtn
            )
        }

        let presentation = AlarmPresentation(
            alert: alertPresentation,
            countdown: AlarmPresentation.Countdown(title: LocalizedStringResource(stringLiteral: title))
        )
        let attributes = AlarmAttributes<OmniAlarmMetadata>(
            presentation: presentation,
            metadata: OmniAlarmMetadata(title: title, alarmTypeRaw: "快捷提醒", launchScheme: nil),
            tintColor: .orange
        )
        let resolvedSound = Self.resolveAlarmKitAlertSound(for: soundName)
        let config = AlarmManager.AlarmConfiguration<OmniAlarmMetadata>.timer(
            duration: durationSeconds,
            attributes: attributes,
            stopIntent: StopOmniAlarmIntent(alarmIDString: id.uuidString, slotIDString: id.uuidString),
            sound: resolvedSound
        )

        do {
            _ = try await AlarmManager.shared.schedule(id: id, configuration: config)
            scheduledAlarmKitIDs.insert(id)
            return true
        } catch {
            self.lastAlarmKitError = error.localizedDescription
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = "倒计时时间到"
            content.sound = soundName == AlarmItem.systemDefaultSoundName
                ? .default
                : UNNotificationSound(named: UNNotificationSoundName(soundName))
            content.categoryIdentifier = Self.notificationCategoryID
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, durationSeconds), repeats: false)
            let req = UNNotificationRequest(identifier: "reserved_timer_\(id.uuidString)", content: content, trigger: trigger)
            try? await UNUserNotificationCenter.current().add(req)
            return false
        }
    }

    func cancelQuickTimer(id: UUID) {
        try? AlarmManager.shared.cancel(id: id)
        scheduledAlarmKitIDs.remove(id)
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["reserved_timer_\(id.uuidString)"])
    }

    private func scheduleSingleNotification(
        identifier: String,
        alarm: AlarmItem,
        fireDate: Date,
        reason: String
    ) async {
        let content = UNMutableNotificationContent()
        content.title = alarm.displayTitle
        if alarm.attachmentNote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            content.body = reason
        } else {
            content.body = "\(reason) · \(alarm.attachmentNote)"
        }
        content.sound = alarm.soundName == AlarmItem.systemDefaultSoundName
            ? .default
            : UNNotificationSound(named: UNNotificationSoundName(alarm.soundName))
        content.categoryIdentifier = Self.notificationCategoryID
        content.userInfo = [
            "alarmID": alarm.id.uuidString,
            "soundName": alarm.soundName
        ]
        if #available(iOS 15.0, *) {
            content.interruptionLevel = .timeSensitive
        }

        let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: fireDate)
        let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
        try? await UNUserNotificationCenter.current().add(request)
    }

    func matchesSlotID(_ slotID: UUID, logicalAlarmID: UUID) -> Bool {
        if slotID == logicalAlarmID { return true }
        for slot in 0..<Self.maxGlobalAlarmKitFixedSlots {
            if deterministicSlotUUID(base: logicalAlarmID, slot: slot) == slotID {
                return true
            }
        }
        return false
    }

    private func deterministicSlotUUID(base: UUID, slot: Int) -> UUID {
        guard slot > 0 else { return base }
        var bytes = base.uuid
        bytes.15 = bytes.15 &+ UInt8(truncatingIfNeeded: slot * 17)
        return UUID(uuid: bytes)
    }
}
