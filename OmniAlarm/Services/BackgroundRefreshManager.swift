import Foundation
import BackgroundTasks
import WidgetKit

/// 合规后台刷新队列守护（BGAppRefreshTask）
/// 当用户长期未打开前台界面时，由系统定期后台唤醒补齐 60 条滚动通知队列并刷新桌面/锁屏小组件。
enum BackgroundRefreshManager {
    static let refreshTaskIdentifier = "com.personal.omnialarm.refresh"

    static func registerBackgroundTask(onRefresh: @escaping @Sendable () async -> Void) {
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: refreshTaskIdentifier,
            using: nil
        ) { task in
            guard let appRefreshTask = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            scheduleNextAppRefresh()

            let workTask = Task {
                await onRefresh()
                WidgetCenter.shared.reloadAllTimelines()
                appRefreshTask.setTaskCompleted(success: true)
            }

            appRefreshTask.expirationHandler = {
                workTask.cancel()
                appRefreshTask.setTaskCompleted(success: false)
            }
        }
    }

    static func scheduleNextAppRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: refreshTaskIdentifier)
        // 请求约 6 小时后进行一次轻量队列补齐检查
        request.earliestBeginDate = Date(timeIntervalSinceNow: 6 * 3600)
        try? BGTaskScheduler.shared.submit(request)
    }
}
