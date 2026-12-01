import SwiftUI

struct MainContainerView: View {
    @Bindable var store: AlarmStore
    @State private var selectedTab: AppTab = .home
    @State private var showingTypeSelector: Bool = false
    @State private var addingDraft: AlarmItem? = nil
    @State private var editingAlarm: AlarmItem? = nil
    @State private var openSettingsOnAppear: Bool = false

    var body: some View {
        ZStack(alignment: .bottom) {
            Group {
                switch selectedTab {
                case .home:
                    HomeView(
                        store: store,
                        onEditAlarm: { alarm in editingAlarm = alarm },
                        onAddQuick: { handlePlusButtonTapped() }
                    )
                case .schedule:
                    ScheduleCalendarView(
                        store: store,
                        onEditAlarm: { alarm in editingAlarm = alarm }
                    )
                case .reminder:
                    ReminderHubView(store: store)
                case .profile:
                    ProfileSettingsView(
                        store: store,
                        openSettingsImmediately: openSettingsOnAppear
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            LiquidGlassTabBar(
                selectedTab: $selectedTab,
                onAddTapped: { handlePlusButtonTapped() }
            )
        }
        .overlay(alignment: .top) {
            if let toast = store.toastMessage {
                Text(toast)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Capsule().fill(Color.black.opacity(0.82)))
                    .shadow(color: .black.opacity(0.15), radius: 8, y: 4)
                    .padding(.top, 6)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .animation(.spring(duration: 0.3), value: store.toastMessage)
            }
        }
        .overlay {
            if store.isLockedByBiometrics {
                biometricLockOverlay
            }
        }
        .fullScreenCover(item: $store.fullScreenRingingAlarm) { ringing in
            FullScreenRingingView(
                alarm: ringing,
                onSnooze: { store.snoozeFullScreenRinging() },
                onStopAndOpen: { store.dismissFullScreenRinging(openTargetApp: true) }
            )
        }
        .fullScreenCover(isPresented: $showingTypeSelector) {
            AlarmTypeSelectorView(
                store: store,
                highlightedType: store.settings.lastSelectedAlarmType,
                showDontPopAgainToggle: true
            ) { chosenType in
                showingTypeSelector = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    openNewAlarmEditor(presetType: chosenType)
                }
            }
        }
        .fullScreenCover(item: $addingDraft) { draft in
            AddEditAlarmView(
                store: store,
                existingAlarm: nil,
                initialDraft: draft
            )
        }
        .fullScreenCover(item: $editingAlarm) { alarm in
            AddEditAlarmView(
                store: store,
                existingAlarm: alarm,
                initialDraft: nil
            )
        }
        .onAppear {
            applyLaunchArgumentsIfPresent()
        }
    }

    private func handlePlusButtonTapped() {
        if store.settings.skipTypePickerOnAdd {
            openNewAlarmEditor(presetType: store.settings.lastSelectedAlarmType)
        } else {
            showingTypeSelector = true
        }
    }

    private func openNewAlarmEditor(presetType: AlarmType? = nil, useAlarmKitOverride: Bool? = nil) {
        var draft = AlarmItem()
        let nowComps = Calendar.current.dateComponents([.hour, .minute], from: Date().addingTimeInterval(300))
        draft.hour = nowComps.hour ?? 7
        draft.minute = nowComps.minute ?? 30
        if store.settings.defaultDisablePowerMode {
            draft.powerMode = false
        }
        if let presetType {
            draft.type = presetType
        }
        if let useAlarmKitOverride {
            draft.useAlarmKit = useAlarmKitOverride
        }
        addingDraft = draft
    }

    private func applyLaunchArgumentsIfPresent() {
        let args = ProcessInfo.processInfo.arguments
        if let tabIdx = args.firstIndex(of: "--tab"), tabIdx + 1 < args.count {
            switch args[tabIdx + 1] {
            case "home": selectedTab = .home
            case "schedule": selectedTab = .schedule
            case "reminder": selectedTab = .reminder
            case "profile": selectedTab = .profile
            default: break
            }
        }
        if args.contains("--open-type-selector") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                showingTypeSelector = true
            }
        } else if args.contains("--open-editor-shift") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                openNewAlarmEditor(presetType: .shift, useAlarmKitOverride: true)
            }
        } else if args.contains("--open-editor-voice") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                openNewAlarmEditor(presetType: .standard, useAlarmKitOverride: false)
            }
        } else if args.contains("--open-settings") {
            selectedTab = .profile
            openSettingsOnAppear = true
        } else if args.contains("--open-full-alert") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                if let first = store.alarms.first {
                    store.fullScreenRingingAlarm = first
                }
            }
        } else if args.contains("--open-editor-specific") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                openNewAlarmEditor(presetType: .specificDate)
            }
        }
    }

    private var biometricLockOverlay: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial).ignoresSafeArea()
            VStack(spacing: 18) {
                Image(systemName: "faceid")
                    .font(.system(size: 52))
                    .foregroundStyle(.blue)
                Text("全能闹钟已锁定")
                    .font(.title3.bold())
                Text("请验证面容或锁屏密码以访问您的个人闹钟")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Button {
                    store.unlockWithBiometrics()
                } label: {
                    Text("点击验证解锁")
                        .font(.subheadline.bold())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 28)
                        .padding(.vertical, 12)
                        .background(Capsule().fill(Color.blue))
                }
            }
            .padding(32)
        }
    }
}
