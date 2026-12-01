import Foundation
import AppIntents
import AlarmKit
import WidgetKit

extension Notification.Name {
    static let omniAlarmDidStopFromIntent = Notification.Name("omniAlarmDidStopFromIntent")
    static let omniAlarmDidSnoozeFromIntent = Notification.Name("omniAlarmDidSnoozeFromIntent")
    static let omniAlarmDidAlertInForeground = Notification.Name("omniAlarmDidAlertInForeground")
}

/// iOS 26 AlarmKit 锁屏 / 灵动岛「关闭闹钟」系统级交互 Intent
/// 同时编入主工程与 OmniAlarmWidgetExtension，通过 App Group 共享队列确保无论哪个进程唤醒都能完成单次闹钟归位与后续排班同步。
struct StopOmniAlarmIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "关闭全能闹钟"
    static var description = IntentDescription("停止当前响铃，自动续期后续排班并按需打开指定应用。")

    @Parameter(title: "闹钟标识")
    var alarmIDString: String

    @Parameter(title: "系统调度槽位标识")
    var slotIDString: String

    @Parameter(title: "关闭后打开URL")
    var launchURLString: String

    init() {
        self.alarmIDString = ""
        self.slotIDString = ""
        self.launchURLString = ""
    }

    init(alarmIDString: String, slotIDString: String? = nil, launchURLString: String? = nil) {
        self.alarmIDString = alarmIDString
        self.slotIDString = slotIDString ?? alarmIDString
        self.launchURLString = launchURLString ?? ""
    }

    func perform() async throws -> some IntentResult & OpensIntent {
        let targetSlot = slotIDString.isEmpty ? alarmIDString : slotIDString
        if let slotUUID = UUID(uuidString: targetSlot) {
            try? AlarmManager.shared.stop(id: slotUUID)
        }
        let idCopy = alarmIDString
        SharedAlarmIntentBridge.enqueuePendingStop(alarmIDString: idCopy)
        await MainActor.run {
            NotificationCenter.default.post(
                name: .omniAlarmDidStopFromIntent,
                object: nil,
                userInfo: ["alarmID": idCopy]
            )
            WidgetCenter.shared.reloadAllTimelines()
        }

        if !launchURLString.isEmpty, let targetURL = URL(string: launchURLString) {
            return .result(opensIntent: OpenURLIntent(targetURL))
        }
        return .result()
    }
}

/// iOS 26 AlarmKit 锁屏 / 灵动岛「稍后提醒」系统级交互 Intent
struct SnoozeOmniAlarmIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "稍后提醒闹钟"
    static var description = IntentDescription("推迟当前响铃进入倒计时状态。")

    @Parameter(title: "闹钟标识")
    var alarmIDString: String

    @Parameter(title: "系统调度槽位标识")
    var slotIDString: String

    init() {
        self.alarmIDString = ""
        self.slotIDString = ""
    }

    init(alarmIDString: String, slotIDString: String? = nil) {
        self.alarmIDString = alarmIDString
        self.slotIDString = slotIDString ?? alarmIDString
    }

    func perform() async throws -> some IntentResult {
        let targetSlot = slotIDString.isEmpty ? alarmIDString : slotIDString
        if let slotUUID = UUID(uuidString: targetSlot) {
            try? AlarmManager.shared.countdown(id: slotUUID)
        }
        let idCopy = alarmIDString
        await MainActor.run {
            NotificationCenter.default.post(
                name: .omniAlarmDidSnoozeFromIntent,
                object: nil,
                userInfo: ["alarmID": idCopy]
            )
            WidgetCenter.shared.reloadAllTimelines()
        }
        return .result()
    }
}
