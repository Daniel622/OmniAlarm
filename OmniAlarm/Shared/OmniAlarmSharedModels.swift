import Foundation
import AlarmKit
import WidgetKit

/// 主工程与 WidgetExtension 共享的 AlarmKit 元数据结构
struct OmniAlarmMetadata: AlarmMetadata {
    var title: String
    var alarmTypeRaw: String
    var launchScheme: String?
}

/// 主工程向小组件同步的轻量快照模型
struct WidgetAlarmSnapshot: Codable, Equatable {
    var nextAlarmTitle: String?
    var nextAlarmTimeText: String?
    var nextAlarmFireDate: Date?
    var nextAlarmReason: String?
    var activeAlarmCount: Int
    var todayBadgeText: String? // 休 / 班 / 假 / 加
    var todayLunarText: String
    var updatedAt: Date

    static let placeholder = WidgetAlarmSnapshot(
        nextAlarmTitle: "主力轮班 · 早班唤醒",
        nextAlarmTimeText: "07:30",
        nextAlarmFireDate: Date().addingTimeInterval(3600 * 8),
        nextAlarmReason: "轮班第 2 天",
        activeAlarmCount: 4,
        todayBadgeText: nil,
        todayLunarText: "农历十月廿二",
        updatedAt: Date()
    )
}

enum SharedWidgetBridge {
    static let appGroupIdentifier = "group.com.personal.omnialarm"
    private static let snapshotKey = "omni_alarm_widget_snapshot_v3"

    private static var sharedDefaults: UserDefaults {
        UserDefaults(suiteName: appGroupIdentifier) ?? .standard
    }

    static func saveSnapshot(_ snapshot: WidgetAlarmSnapshot) {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .deferredToDate
        if let data = try? enc.encode(snapshot) {
            sharedDefaults.set(data, forKey: snapshotKey)
            UserDefaults.standard.set(data, forKey: snapshotKey)
        }
        WidgetCenter.shared.reloadAllTimelines()
    }

    static func loadSnapshot() -> WidgetAlarmSnapshot {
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
        if let data = sharedDefaults.data(forKey: snapshotKey),
           let snap = try? dec.decode(WidgetAlarmSnapshot.self, from: data) {
            return snap
        }
        if let data = UserDefaults.standard.data(forKey: snapshotKey),
           let snap = try? dec.decode(WidgetAlarmSnapshot.self, from: data) {
            return snap
        }
        return .placeholder
    }
}

enum SharedAlarmIntentBridge {
    private static let pendingStopIDsKey = "omni_alarm_pending_stop_ids_v1"

    private static var sharedDefaults: UserDefaults {
        UserDefaults(suiteName: SharedWidgetBridge.appGroupIdentifier) ?? .standard
    }

    static func enqueuePendingStop(alarmIDString: String) {
        guard !alarmIDString.isEmpty else { return }
        var current = sharedDefaults.stringArray(forKey: pendingStopIDsKey) ?? []
        if !current.contains(alarmIDString) {
            current.append(alarmIDString)
            sharedDefaults.set(current, forKey: pendingStopIDsKey)
        }
    }

    static func drainPendingStopIDs() -> [String] {
        let current = sharedDefaults.stringArray(forKey: pendingStopIDsKey) ?? []
        if !current.isEmpty {
            sharedDefaults.removeObject(forKey: pendingStopIDsKey)
        }
        return current
    }
}
