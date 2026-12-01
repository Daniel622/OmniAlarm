import SwiftUI
import UniformTypeIdentifiers

struct ProfileSettingsView: View {
    @Bindable var store: AlarmStore
    var openSettingsImmediately: Bool = false

    @State private var navigateToSettings: Bool = false
    @State private var authSummaryText: String = AlarmKitEngine.shared.authorizationSummary
    @State private var diagnosticReport: PermissionDiagnosticReport? = nil
    @State private var showingDiagnosticAlert: Bool = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    topActionToolbar
                    personalVipHeaderCard
                    antiMissSystemDiagnosticsCard
                    backupNavigationCard
                    supportAndHolidayCard
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .padding(.bottom, 145)
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationBarHidden(true)
            .navigationDestination(isPresented: $navigateToSettings) {
                AppSettingsDetailView(store: store)
            }
            .alert("iOS 26 静音响铃权限诊断", isPresented: $showingDiagnosticAlert) {
                Button("启动 5 秒静音强震实测") {
                    Task {
                        let res = await AlarmKitEngine.shared.scheduleFiveSecondSilentModeTest()
                        store.showToast(res.message)
                    }
                }
                Button("体验全屏大屏响铃页") {
                    let sample = store.alarms.first ?? AlarmItem(
                        title: "全屏强震响铃实测",
                        type: .standard,
                        soundName: "急促雷达强醒.caf"
                    )
                    store.presentFullScreenRinging(sample)
                }
                if diagnosticReport?.alarmKitAuthorized == false {
                    Button("前往系统设置开启权限") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                }
                Button("关闭", role: .cancel) {}
            } message: {
                if let report = diagnosticReport {
                    let errorLine = report.lastAlarmKitError.map { "\n• 最近调度异常：\($0)" } ?? ""
                    Text("""
                    • 系统 AlarmKit 闹铃权限：\(report.alarmKitStateText)
                    • 本地通知权限：\(report.notificationAuthorized ? "已授权" : "未授权")
                    • Critical Alerts 特权：\(report.criticalAlertsSupported ? "已启用" : "未持有（个人自签证书受 Apple 限制无法获批，仅靠 AlarmKit 穿透静音）")
                    • 已注册系统静音穿透槽位：\(report.systemScheduledAlarmKitCount) 个
                    • 本地通知滚动队列占用：\(report.rollingNotificationQueueCount)/60\(errorLine)

                    注意：锁屏态震动完全由 iOS 系统控制。请确认 iPhone「设置 → 声音与触感 → 触感」已设为「始终播放/静音模式下播放」，关闭 Apple Watch 通知镜像，并调高「铃声与提示音」音量。
                    """)
                }
            }
            .onAppear {
                authSummaryText = AlarmKitEngine.shared.authorizationSummary
                store.refreshCustomRingtones()
                store.refreshBackupList()
                if openSettingsImmediately {
                    navigateToSettings = true
                }
            }
        }
    }

    private var topActionToolbar: some View {
        HStack {
            Spacer()
            HStack(spacing: 18) {
                Button {
                    navigateToSettings = true
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.primary)
                }

                Button {
                    store.createManualBackupSnapshot()
                } label: {
                    Image(systemName: "square.and.arrow.down")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.primary)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background(
                Capsule()
                    .fill(Color(.secondarySystemGroupedBackground))
                    .shadow(color: .black.opacity(0.06), radius: 6, y: 2)
            )
        }
    }

    private var personalVipHeaderCard: some View {
        HStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Color.orange.opacity(0.85), Color.yellow.opacity(0.75)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 64, height: 64)
                Image(systemName: "crown.fill")
                    .font(.system(size: 28))
                    .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 5) {
                Text("个人独立全能版 v3.0")
                    .font(.title3.bold())
                Text("永久全功能解锁 · 无广告 · 锁屏小组件与本地备份已就绪")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("iOS 26 闹铃权限：\(authSummaryText)")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.blue)
            }
            Spacer()
        }
        .padding(15)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color.blue.opacity(0.11), Color(.secondarySystemGroupedBackground)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        )
    }

    private var antiMissSystemDiagnosticsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("防漏响环境与配额监控", systemImage: "checkmark.shield.fill")
                    .font(.subheadline.bold())
                    .foregroundStyle(.blue)
                Spacer()
                Text("队列 \(store.registeredQueueCount)/\(AlarmKitEngine.maxNotificationQueueSlots)")
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color(.tertiarySystemGroupedBackground)))
            }

            if AlarmKitEngine.shared.isPermissionDenied {
                HStack {
                    Text("系统闹铃权限已被拒绝，可能导致静音模式下漏响")
                        .font(.caption)
                        .foregroundStyle(.red)
                    Spacer()
                    Button("去开启") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                    .font(.caption.bold())
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .controlSize(.mini)
                }
            }

            VStack(alignment: .leading, spacing: 5) {
                Label("Apple Watch 防分流：若佩戴手表锁屏手机不响，请在 iPhone「Watch App → 通知」关闭本 App 镜像。", systemImage: "applewatch.watchface")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Label("StandBy 待机模式：横屏充电进入待机显示时，建议开启「全新闹钟模式 (AlarmKit)」保障完整响铃。", systemImage: "iphone.gen3.landscape")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private var backupNavigationCard: some View {
        NavigationLink {
            LocalBackupManagerView(store: store)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "externaldrive.fill.badge.checkmark")
                    .foregroundStyle(.blue)
                    .font(.title3)
                Text("本地自动备份与文件导出导入")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.88)
                Spacer(minLength: 4)
                Text("\(store.backupRecords.count) 份快照")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize()
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
            )
        }
        .buttonStyle(.plain)
    }

    private var supportAndHolidayCard: some View {
        VStack(spacing: 0) {
            NavigationLink {
                UsageHelpDetailView()
            } label: {
                menuRow(icon: "questionmark.circle", color: .teal, title: "使用帮助", trailing: "小组件与静音穿透说明")
            }
            .buttonStyle(.plain)

            Divider().padding(.leading, 48)

            Button {
                Task {
                    let report = await AlarmKitEngine.shared.runPermissionDiagnostics()
                    authSummaryText = AlarmKitEngine.shared.authorizationSummary
                    diagnosticReport = report
                    showingDiagnosticAlert = true
                }
            } label: {
                menuRow(icon: "bell.badge.fill", color: .orange, title: "iOS 26 静音响铃权限检测", trailing: "点击诊断与实测")
            }
            .buttonStyle(.plain)

            Divider().padding(.leading, 48)

            NavigationLink {
                RingtoneManagerView(store: store)
            } label: {
                let totalCount = AlarmItem.previewableBuiltInSounds.count + store.customRingtones.count
                menuRow(icon: "music.note.list", color: .green, title: "铃声库与外部音频导入", trailing: "共 \(totalCount) 首")
            }
            .buttonStyle(.plain)

            Divider().padding(.leading, 48)

            NavigationLink {
                HolidayManagementView(store: store)
            } label: {
                menuRow(icon: "calendar.badge.checkmark", color: .blue, title: "节假日在线更新与自定义假期", trailing: "\(store.customHolidays.count) 项自定")
            }
            .buttonStyle(.plain)
        }
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private func menuRow(icon: String, color: Color, title: String, trailing: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(color)
                .frame(width: 24)
            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.88)
            Spacer(minLength: 4)
            Text(trailing)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize()
            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
    }
}

// MARK: - 设置详情页

struct AppSettingsDetailView: View {
    @Bindable var store: AlarmStore

    var body: some View {
        List {
            Section {
                HStack {
                    Text("语言")
                    Spacer()
                    Text(store.settings.language)
                        .foregroundStyle(.secondary)
                }

                HStack {
                    Text("开启 面容 / 指纹解锁")
                    Spacer()
                    YesNoPillToggle(isOn: Binding(
                        get: { store.settings.biometricLockEnabled },
                        set: { newVal in
                            store.settings.biometricLockEnabled = newVal
                            store.persistAndSync(createBackupSnapshot: false)
                        }
                    ))
                }

                Picker("外观", selection: Binding(
                    get: { store.settings.appearance },
                    set: { val in
                        store.settings.appearance = val
                        store.persistAndSync(createBackupSnapshot: false)
                    }
                )) {
                    ForEach(AppAppearanceMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }

                HStack {
                    Text("点击 + 弹出闹钟类型选择")
                    Spacer()
                    YesNoPillToggle(isOn: Binding(
                        get: { !store.settings.skipTypePickerOnAdd },
                        set: { showSelector in
                            store.settings.skipTypePickerOnAdd = !showSelector
                            store.persistAndSync(createBackupSnapshot: false)
                        }
                    ))
                }

                HStack {
                    Text("默认关闭强力模式")
                    Spacer()
                    YesNoPillToggle(isOn: Binding(
                        get: { store.settings.defaultDisablePowerMode },
                        set: { val in
                            store.settings.defaultDisablePowerMode = val
                            store.persistAndSync(createBackupSnapshot: false)
                        }
                    ))
                }

                HStack {
                    Text("允许闹钟暂停")
                    Spacer()
                    YesNoPillToggle(isOn: Binding(
                        get: { store.settings.allowAlarmPause },
                        set: { val in
                            store.settings.allowAlarmPause = val
                            store.persistAndSync(createBackupSnapshot: false)
                        }
                    ))
                }

                HStack(spacing: 12) {
                    Text("字体")
                    Image(systemName: "exclamationmark.circle")
                        .foregroundStyle(.blue)
                    Slider(
                        value: Binding(
                            get: { store.settings.fontScale },
                            set: { val in
                                store.settings.fontScale = val
                                store.persistAndSync(createBackupSnapshot: false)
                            }
                        ),
                        in: 0.9...1.2,
                        step: 0.05
                    )
                    Text("大")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                HStack {
                    Text("日程")
                    Spacer()
                    DualOptionPillSwitch(
                        leftTitle: "周日",
                        rightTitle: "周一",
                        selectRight: Binding(
                            get: { store.settings.weekStartsOnMonday },
                            set: { val in
                                store.settings.weekStartsOnMonday = val
                                store.persistAndSync(createBackupSnapshot: false)
                            }
                        )
                    )
                }

                HStack {
                    Text("排序")
                    Spacer()
                    DualOptionPillSwitch(
                        leftTitle: "编辑时间",
                        rightTitle: "响铃时间",
                        selectRight: Binding(
                            get: { store.settings.sortByRingTime },
                            set: { val in
                                store.settings.sortByRingTime = val
                                store.persistAndSync(createBackupSnapshot: false)
                            }
                        )
                    )
                }

                HStack {
                    Text("日期选择器样式")
                    Spacer()
                    DualOptionPillSwitch(
                        leftTitle: "滚动",
                        rightTitle: "日历",
                        selectRight: Binding(
                            get: { store.settings.useCalendarDatePicker },
                            set: { val in
                                store.settings.useCalendarDatePicker = val
                                store.persistAndSync(createBackupSnapshot: false)
                            }
                        )
                    )
                }
            }
        }
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 本地自动备份与外部文件导出导入页

struct LocalBackupManagerView: View {
    @Bindable var store: AlarmStore
    @State private var showingExporter: Bool = false
    @State private var showingImporter: Bool = false
    @State private var exportDocument: BackupTransferDocument? = nil
    @State private var sharedImportFiles: [URL] = []
    @State private var importErrorMessage: String? = nil

    private var defaultExportFileName: String {
        let df = DateFormatter()
        df.dateFormat = "yyyyMMdd_HHmm"
        return "OmniAlarm_Backup_\(df.string(from: Date()))"
    }

    var body: some View {
        List {
            Section("跨重装防丢备份 (支持 .json 与兼容 .okbackup)") {
                Button {
                    if let data = store.currentBackupData() {
                        exportDocument = BackupTransferDocument(jsonData: data)
                        showingExporter = true
                    }
                } label: {
                    Label("导出备份文件到「文件」App / iCloud", systemImage: "square.and.arrow.up.fill")
                        .font(.subheadline.bold())
                }

                Button {
                    showingImporter = true
                } label: {
                    Label("从「文件」App 选择备份恢复 (.json/.okbackup)", systemImage: "square.and.arrow.down.on.square.fill")
                        .font(.subheadline.bold())
                }

                Button {
                    do {
                        _ = try store.importExternalBackupFromClipboard()
                    } catch {
                        importErrorMessage = error.localizedDescription
                    }
                } label: {
                    Label("从剪贴板粘贴 JSON 备份一键导入", systemImage: "doc.on.clipboard")
                        .font(.subheadline)
                }
            }

            if !sharedImportFiles.isEmpty {
                Section("「我的 iPhone → 全能闹钟」目录中的备份") {
                    ForEach(sharedImportFiles, id: \.path) { fileURL in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(fileURL.lastPathComponent)
                                    .font(.caption.monospaced())
                                    .lineLimit(1)
                                Text(fileURL.pathExtension.lowercased() == "okbackup" ? "兼容备份 (.okbackup)" : "OmniAlarm JSON 备份")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("导入") {
                                Task {
                                    do {
                                        _ = try await store.importExternalBackupFileAsync(from: fileURL)
                                    } catch {
                                        importErrorMessage = error.localizedDescription
                                    }
                                }
                            }
                            .font(.caption.bold())
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                    }
                }
            }

            Section("应用沙盒自动快照设置") {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("自动保存到手机本地后台")
                            .font(.subheadline.bold())
                        Text("每次增删改闹钟或排班后自动生成毫秒级快照。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    YesNoPillToggle(isOn: Binding(
                        get: { store.settings.autoLocalBackupEnabled },
                        set: { val in
                            store.settings.autoLocalBackupEnabled = val
                            store.persistAndSync(createBackupSnapshot: false)
                        }
                    ))
                }

                Button {
                    store.createManualBackupSnapshot()
                } label: {
                    Label("立即创建沙盒备份快照", systemImage: "externaldrive.badge.plus")
                        .font(.subheadline)
                }
            }

            Section {
                if store.backupRecords.isEmpty {
                    Text("暂无备份记录")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(store.backupRecords) { item in
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.fileName)
                                    .font(.caption.monospaced())
                                    .lineLimit(1)
                                Text("包含 \(item.alarmCount) 个闹钟 · \(item.fileSizeBytes) 字节")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("恢复") {
                                store.restoreFromBackup(item)
                            }
                            .font(.caption.bold())
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)

                            Button(role: .destructive) {
                                withAnimation {
                                    store.deleteBackupRecord(item)
                                }
                            } label: {
                                Image(systemName: "trash")
                                    .font(.subheadline)
                                    .foregroundStyle(.red)
                                    .padding(4)
                            }
                            .buttonStyle(.plain)
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) {
                                store.deleteBackupRecord(item)
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                }
            } header: {
                HStack {
                    Text("沙盒历史快照列表 (\(store.backupRecords.count))")
                    Spacer()
                    if store.backupRecords.count > 1 {
                        Button("清理旧快照") {
                            withAnimation {
                                store.clearOldBackupsKeepingLatest()
                            }
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.red)
                    }
                }
            }

            Section {
                Color.clear
                    .frame(height: 110)
                    .listRowBackground(Color.clear)
            }
        }
        .navigationTitle("备份与导出恢复")
        .navigationBarTitleDisplayMode(.inline)
        .fileExporter(
            isPresented: $showingExporter,
            document: exportDocument,
            contentType: .json,
            defaultFilename: defaultExportFileName
        ) { result in
            if case .success = result {
                store.showToast("已成功导出备份文件到「文件」")
            }
        }
        .fileImporter(
            isPresented: $showingImporter,
            allowedContentTypes: [.json, .plainText, .data, .item],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                Task {
                    do {
                        _ = try await store.importExternalBackupFileAsync(from: url)
                    } catch {
                        importErrorMessage = "读取或解析失败（\(url.lastPathComponent)）：\(error.localizedDescription)"
                    }
                }
            case .failure(let error):
                importErrorMessage = "文件选择异常：\(error.localizedDescription)"
            }
        }
        .alert("导入备份失败", isPresented: Binding(
            get: { importErrorMessage != nil },
            set: { if !$0 { importErrorMessage = nil } }
        )) {
            Button("确定", role: .cancel) { importErrorMessage = nil }
        } message: {
            Text(importErrorMessage ?? "")
        }
        .onAppear {
            store.refreshBackupList()
            sharedImportFiles = store.listSharedDocumentsImportFiles()
        }
    }
}

// MARK: - 铃声库管理与本地音乐转码导入页

struct RingtoneManagerView: View {
    @Bindable var store: AlarmStore
    @State private var showingAudioImporter: Bool = false

    var body: some View {
        List {
            Section {
                Button {
                    showingAudioImporter = true
                } label: {
                    Label("从手机「文件」导入音频铃声 (mp3/m4a/wav/caf)", systemImage: "plus.circle.fill")
                        .font(.subheadline.bold())
                }
                Text("导入后自动截取前 29 秒并转码写入沙盒 Library/Sounds/，锁屏后台与 iOS 26 静音穿透模式均可正常响铃。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Section("内置精选铃声") {
                ForEach(AlarmItem.previewableBuiltInSounds, id: \.self) { sound in
                    HStack {
                        Image(systemName: "music.note")
                            .foregroundStyle(.blue)
                        Text(sound)
                        Spacer()
                        Button("试听") {
                            AlarmKitEngine.shared.previewSoundFile(sound)
                        }
                        .font(.caption.bold())
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }

            Section("已导入的自定义铃声 (\(store.customRingtones.count))") {
                if store.customRingtones.isEmpty {
                    Text("尚未导入外部铃声")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(store.customRingtones) { item in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.fileName)
                                    .font(.subheadline)
                                Text(String(format: "时长 %.1f 秒 · Library/Sounds", item.durationSeconds))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("试听") {
                                AlarmKitEngine.shared.previewSoundFile(item.fileName)
                            }
                            .font(.caption.bold())
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                            Button(role: .destructive) {
                                store.removeCustomRingtone(item)
                            } label: {
                                Image(systemName: "trash")
                                    .foregroundStyle(.red)
                            }
                            .buttonStyle(.plain)
                            .padding(.leading, 6)
                        }
                    }
                }
            }
        }
        .navigationTitle("铃声管理与导入")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(
            isPresented: $showingAudioImporter,
            allowedContentTypes: [.audio],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                do {
                    let imported = try store.importCustomRingtone(from: url)
                    AlarmKitEngine.shared.previewSoundFile(imported.fileName)
                } catch {
                    store.showToast(error.localizedDescription)
                }
            }
        }
        .onAppear {
            store.refreshCustomRingtones()
        }
        .onDisappear {
            AlarmKitEngine.shared.stopAudioPreview()
        }
    }
}

// MARK: - 节假日在线同步与自定义假期管理页

struct HolidayManagementView: View {
    @Bindable var store: AlarmStore
    @State private var isSyncing: Bool = false
    @State private var syncResultMessage: String? = nil

    @State private var newHolidayName: String = ""
    @State private var newIsLunar: Bool = false
    @State private var newMonth: Int = 1
    @State private var newDay: Int = 1
    @State private var newRepeatsAnnually: Bool = true
    @State private var newIsWorkdayMakeup: Bool = false

    var body: some View {
        List {
            Section("国务院放假调休在线更新") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("当前版本：\(store.holidayDataVersion)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.blue)
                    TextField("远端 JSON 数据源根地址", text: $store.settings.remoteHolidayBaseURL)
                        .font(.caption.monospaced())
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }

                Button {
                    isSyncing = true
                    Task {
                        let msg = await store.syncHolidaysOnline()
                        isSyncing = false
                        syncResultMessage = msg
                    }
                } label: {
                    HStack {
                        Label(isSyncing ? "正在在线同步当年及次年日历..." : "立即在线更新当年与次年放假安排", systemImage: "arrow.triangle.2.circlepath")
                            .font(.subheadline.bold())
                        Spacer()
                        if isSyncing {
                            ProgressView()
                        }
                    }
                }
                .disabled(isSyncing)
            }

            Section("添加自定义节假日 / 公司年假 / 地方假") {
                TextField("假期或调休名称（如：司庆假 / 高温假）", text: $newHolidayName)

                HStack {
                    Text("历法")
                    Spacer()
                    DualOptionPillSwitch(leftTitle: "公历", rightTitle: "农历", selectRight: $newIsLunar)
                }

                HStack {
                    Text("类型")
                    Spacer()
                    DualOptionPillSwitch(leftTitle: "放假(休)", rightTitle: "补班(班)", selectRight: $newIsWorkdayMakeup)
                }

                HStack {
                    Text("日期")
                    Spacer()
                    Picker("月", selection: $newMonth) {
                        ForEach(1...12, id: \.self) { m in Text("\(m)月").tag(m) }
                    }
                    Picker("日", selection: $newDay) {
                        ForEach(1...(newIsLunar ? 30 : 31), id: \.self) { d in Text("\(d)日").tag(d) }
                    }
                }

                HStack {
                    Text("每年重复")
                    Spacer()
                    YesNoPillToggle(isOn: $newRepeatsAnnually)
                }

                Button {
                    let trimmed = newHolidayName.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else {
                        store.showToast("请先输入自定义假期名称")
                        return
                    }
                    let item = CustomHolidayItem(
                        name: trimmed,
                        isLunar: newIsLunar,
                        year: Calendar.current.component(.year, from: Date()),
                        month: newMonth,
                        day: newDay,
                        repeatsAnnually: newRepeatsAnnually,
                        isWorkdayMakeup: newIsWorkdayMakeup
                    )
                    store.addCustomHoliday(item)
                    newHolidayName = ""
                } label: {
                    Label("保存自定义规则", systemImage: "plus.circle.fill")
                        .font(.subheadline.bold())
                }
            }

            Section("已生效的自定义规则 (\(store.customHolidays.count))") {
                if store.customHolidays.isEmpty {
                    Text("暂无自定义地方假或年假规则")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(store.customHolidays) { item in
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.name)
                                    .font(.subheadline.bold())
                                Text(item.summaryText)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(role: .destructive) {
                                store.deleteCustomHoliday(id: item.id)
                            } label: {
                                Image(systemName: "trash")
                                    .foregroundStyle(.red)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .navigationTitle("节假日与自定义假期")
        .navigationBarTitleDisplayMode(.inline)
        .alert("节假日更新结果", isPresented: Binding(
            get: { syncResultMessage != nil },
            set: { if !$0 { syncResultMessage = nil } }
        )) {
            Button("确认", role: .cancel) {}
        } message: {
            Text(syncResultMessage ?? "")
        }
    }
}

// MARK: - 使用帮助页

struct UsageHelpDetailView: View {
    @State private var selectedHelpTab: Int = 0

    var body: some View {
        VStack(spacing: 0) {
            Picker("帮助分类", selection: $selectedHelpTab) {
                Text("全新闹钟模式与小组件").tag(0)
                Text("常规与防漏响指南").tag(1)
            }
            .pickerStyle(.segmented)
            .padding(16)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if selectedHelpTab == 0 {
                        helpSection(
                            title: "1. 什么是 iOS 26 全新闹钟模式？",
                            body: "开启「全新闹钟模式」后，全能闹钟将调用 iOS 26 原生 AlarmKit 系统级权限。即使拨动了物理静音键或开启勿扰模式，闹钟依然准点穿透响铃，并在锁屏和灵动岛原生展示倒计时，不占 64 条通知上限。"
                        )
                        helpSection(
                            title: "2. 如何添加桌面与锁屏小组件？",
                            body: "① 锁屏小组件：长按锁屏空白处 → 自定 → 点击锁屏插件区 → 选择「全能闹钟」完成。\n② 桌面小组件：长按主屏幕空白处 → 点击左上角 + 号 → 搜索「全能闹钟」添加小号或中号卡片。"
                        )
                        helpSection(
                            title: "3. 如何防重装丢失数据？",
                            body: "前往「我的 → 本地自动备份与文件导出导入」，点击「导出备份文件到文件 App」，即使日后重签卸载重装 IPA，也可在 3 秒内导入恢复全部排班与闹钟。"
                        )
                    } else {
                        helpSection(
                            title: "1. 何时使用传统强力响铃模式？",
                            body: "当您在编辑器中将「全新闹钟模式」设为「否」时，可自定义响铃音量（1.0~10.0）、设置响铃连发次数（强力模式）以及开启连续响铃提醒；长按锁屏通知可直接弹出「稍后提醒 5 分钟」或「关闭闹钟」。"
                        )
                        helpSection(
                            title: "2. 日程中的四级优先级矩阵？",
                            body: "严格遵循：单次跳过 (Pass) > 个人日程 (加/假) > 法定节假日与补班 (休/班) > 常规周期与轮班。月历右上角清晰区分「休、班、假、加」四色角标。"
                        )
                        helpSection(
                            title: "3. 连接 Apple Watch 或横屏 StandBy 注意事项",
                            body: "佩戴 Apple Watch 且 iPhone 锁屏时，系统默认将普通通知静默分流至手表震动，请前往 iPhone 的「Watch App - 通知」关闭本应用的镜像通知。横放充电进入 StandBy 待机显示时，请优先开启 iOS 26「全新闹钟模式」。"
                        )
                    }
                }
                .padding(16)
            }
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("使用帮助")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func helpSection(title: String, body: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.headline)
            Text(body)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineSpacing(4)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }
}
