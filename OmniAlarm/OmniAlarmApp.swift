import SwiftUI
import UIKit

@main
struct OmniAlarmApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var store = AlarmStore()

    init() {
        BackgroundRefreshManager.registerBackgroundTask {
            await MainActor.run {
                let tempStore = AlarmStore()
                tempStore.rescheduleRollingQueue()
            }
        }
    }

    var body: some Scene {
        WindowGroup {
            MainContainerView(store: store)
                .preferredColorScheme(store.settings.appearance.colorScheme)
                .dynamicTypeSize(dynamicTypeSize(for: store.settings.fontScale))
                .task {
                    if !ProcessInfo.processInfo.arguments.contains("--suppress-auth-prompt"),
                       ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
                        _ = await AlarmKitEngine.shared.requestPermissionsIfNeeded()
                    }
                    store.checkAndPresentActiveAlertingAlarm()
                }
                .onChange(of: scenePhase) { _, newPhase in
                    if newPhase == .active {
                        store.checkAndPresentActiveAlertingAlarm()
                        store.rescheduleRollingQueue()
                    } else if newPhase == .background {
                        store.rescheduleRollingQueue()
                        BackgroundRefreshManager.scheduleNextAppRefresh()
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
                    store.rescheduleRollingQueue()
                }
                .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in
                    store.rescheduleRollingQueue()
                }
                .onOpenURL { url in
                    Task {
                        do {
                            _ = try await store.importExternalBackupFileAsync(from: url)
                        } catch {
                            store.showToast("打开文件导入失败：\(error.localizedDescription)")
                        }
                    }
                }
        }
    }

    private func dynamicTypeSize(for scale: Double) -> DynamicTypeSize {
        if scale < 0.95 { return .small }
        if scale > 1.12 { return .xLarge }
        if scale > 1.04 { return .large }
        return .medium
    }
}
