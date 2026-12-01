import SwiftUI
import UniformTypeIdentifiers

struct AddEditAlarmView: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var store: AlarmStore
    let existingAlarm: AlarmItem?

    @State private var draft: AlarmItem
    @State private var editingShiftSlotIndex: Int? = nil
    @State private var showingCustomWeekdaySheet: Bool = false
    @State private var showingTypeSelectorSheet: Bool = false
    @State private var showingSoundFileImporter: Bool = false
    @State private var showingRingtonePickerSheet: Bool = false

    init(store: AlarmStore, existingAlarm: AlarmItem?, initialDraft: AlarmItem?) {
        self.store = store
        self.existingAlarm = existingAlarm
        if let existingAlarm {
            _draft = State(initialValue: existingAlarm)
        } else if let initialDraft {
            _draft = State(initialValue: initialDraft)
        } else {
            _draft = State(initialValue: AlarmItem())
        }
    }

    private var pickerTimeBinding: Binding<Date> {
        Binding<Date>(
            get: {
                Calendar.current.date(bySettingHour: draft.hour, minute: draft.minute, second: 0, of: Date()) ?? Date()
            },
            set: { newDate in
                let comps = Calendar.current.dateComponents([.hour, .minute], from: newDate)
                draft.hour = comps.hour ?? 7
                draft.minute = comps.minute ?? 30
            }
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            topNavigationBar

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    topHeroConfigArea
                    primarySettingsCard
                    Text("更多")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                    moreSettingsCard
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 40)
            }
            .background(Color(.systemGroupedBackground))
        }
        .sheet(isPresented: Binding(
            get: { editingShiftSlotIndex != nil },
            set: { if !$0 { editingShiftSlotIndex = nil } }
        )) {
            if let idx = editingShiftSlotIndex, idx < draft.shiftSlots.count {
                ShiftSlotEditorSheet(slot: $draft.shiftSlots[idx])
                    .presentationDetents([.height(340)])
            }
        }
        .fullScreenCover(isPresented: $showingTypeSelectorSheet) {
            AlarmTypeSelectorView(
                store: store,
                highlightedType: draft.type,
                showDontPopAgainToggle: false
            ) { chosenType in
                draft.type = chosenType
                showingTypeSelectorSheet = false
            }
        }
        .sheet(isPresented: $showingRingtonePickerSheet) {
            RingtonePickerSheet(
                selectedSound: $draft.soundName,
                volume: draft.volume,
                onImportAudio: {
                    showingRingtonePickerSheet = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                        showingSoundFileImporter = true
                    }
                }
            )
            .presentationDetents([.medium, .large])
        }
        .fileImporter(
            isPresented: $showingSoundFileImporter,
            allowedContentTypes: [.audio],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let firstURL = urls.first {
                do {
                    let imported = try store.importCustomRingtone(from: firstURL)
                    draft.soundName = imported.fileName
                    AlarmKitEngine.shared.previewSoundFile(imported.fileName, volume: draft.volume)
                } catch {
                    store.showToast(error.localizedDescription)
                }
            }
        }
        .onDisappear {
            AlarmKitEngine.shared.stopAudioPreview()
        }
    }

    // MARK: - Top Navigation Bar (`←` | `添加闹钟` | `保存并退出`)

    private var topNavigationBar: some View {
        HStack {
            Button {
                dismiss()
            } label: {
                Image(systemName: "arrow.left")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 40, height: 40)
                    .background(
                        Circle()
                            .fill(Color(.systemBackground))
                            .shadow(color: .black.opacity(0.08), radius: 4, y: 2)
                    )
            }
            .buttonStyle(.plain)

            Spacer()

            Text(existingAlarm == nil ? "添加闹钟" : "编辑闹钟")
                .font(.headline)

            Spacer()

            Button {
                if draft.type == .specificDate {
                    var comps = Calendar.current.dateComponents([.year, .month, .day], from: draft.specificDate)
                    comps.hour = draft.hour
                    comps.minute = draft.minute
                    comps.second = 0
                    if let syncedDate = Calendar.current.date(from: comps) {
                        draft.specificDate = syncedDate
                    }
                }
                AlarmKitEngine.shared.stopAudioPreview()
                store.upsertAlarm(draft)
                dismiss()
            } label: {
                Text("保存并退出")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(
                        Capsule()
                            .fill(Color(.systemBackground))
                            .shadow(color: .black.opacity(0.08), radius: 4, y: 2)
                    )
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color(.systemGroupedBackground))
    }

    // MARK: - Dynamic Top Time / Shift Grid / Specific Date Picker

    @ViewBuilder
    private var topHeroConfigArea: some View {
        switch draft.type {
        case .shift:
            VStack(spacing: 10) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        Text("模板:")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        ForEach(ShiftPresetTemplate.allCases) { preset in
                            Button {
                                withAnimation(.snappy(duration: 0.2)) {
                                    let slots = preset.generatedSlots
                                    draft.shiftCycleDays = slots.count
                                    draft.shiftSlots = slots
                                }
                            } label: {
                                Text(preset.rawValue)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.blue)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                                    .background(Capsule().fill(Color.blue.opacity(0.12)))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                let cols = Array(repeating: GridItem(.flexible(), spacing: 12), count: 3)
                LazyVGrid(columns: cols, spacing: 12) {
                    ForEach(Array(draft.shiftSlots.enumerated()), id: \.element.id) { idx, slot in
                        ShiftSlotCardView(slot: slot) {
                            editingShiftSlotIndex = idx
                        }
                    }
                }
                Text("*点击上方模板快速排班，或点击任意方格单独设置时间/休息")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
            )

        case .specificDate:
            VStack(spacing: 10) {
                Text(specificDateHeaderString)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .padding(.top, 10)
                    .padding(.bottom, 2)

                if store.settings.useCalendarDatePicker {
                    DatePicker("", selection: $draft.specificDate, displayedComponents: [.date])
                        .datePickerStyle(.graphical)
                        .environment(\.locale, Locale(identifier: "zh_CN"))
                } else {
                    DatePicker("", selection: $draft.specificDate, displayedComponents: [.date])
                        .datePickerStyle(.wheel)
                        .labelsHidden()
                        .environment(\.locale, Locale(identifier: "zh_CN"))
                        .frame(height: 136)
                        .clipped()
                }

                Divider()

                DatePicker("", selection: pickerTimeBinding, displayedComponents: [.hourAndMinute])
                    .datePickerStyle(.wheel)
                    .labelsHidden()
                    .environment(\.locale, Locale(identifier: "en_GB"))
                    .frame(height: 136)
                    .clipped()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
            )

        case .monthly, .annual:
            VStack(spacing: 10) {
                DatePicker("", selection: pickerTimeBinding, displayedComponents: [.hourAndMinute])
                    .datePickerStyle(.wheel)
                    .labelsHidden()
                    .environment(\.locale, Locale(identifier: "en_GB"))
                    .frame(height: 155)
                    .clipped()

                Picker("日历模式", selection: $draft.calendarMode) {
                    ForEach(CalendarMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 8)
                .padding(.bottom, 6)
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
            )

        default:
            VStack {
                DatePicker("", selection: pickerTimeBinding, displayedComponents: [.hourAndMinute])
                    .datePickerStyle(.wheel)
                    .labelsHidden()
                    .environment(\.locale, Locale(identifier: "en_GB"))
                    .frame(height: 165)
                    .clipped()
            }
            .frame(maxWidth: .infinity)
            .padding(8)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
            )
        }
    }

    // MARK: - Primary Config Card

    private var primarySettingsCard: some View {
        VStack(spacing: 0) {
            // 闹钟类型（点击打开可视化卡片选择页）
            formRow(title: "闹钟类型") {
                Button {
                    showingTypeSelectorSheet = true
                } label: {
                    HStack(spacing: 4) {
                        Text(draft.type.rawValue)
                            .font(.body)
                            .foregroundStyle(.blue)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.blue.opacity(0.75))
                    }
                }
                .buttonStyle(.plain)
            }

            Divider().padding(.leading, 16)

            // Type-specific rows
            typeSpecificRows

            // 闹钟名称（支持回车多行输入）
            HStack(alignment: .top, spacing: 12) {
                Text("闹钟名称")
                    .font(.body)
                    .padding(.top, 2)
                Spacer()
                TextField("请输入闹钟名称", text: $draft.title, axis: .vertical)
                    .multilineTextAlignment(.trailing)
                    .font(.subheadline)
                    .lineLimit(1...6)
                    .submitLabel(.return)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Divider().padding(.leading, 16)

            // 铃声（点击弹出独立铃声试听与选择页，实时绑定到 draft.soundName）
            formRow(title: "铃声") {
                Button {
                    showingRingtonePickerSheet = true
                } label: {
                    HStack(spacing: 4) {
                        Text(draft.soundName)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }
                .buttonStyle(.plain)
            }

            if draft.type == .monthly || draft.type == .annual {
                Divider().padding(.leading, 16)
                formRow(title: "提前", infoHint: true) {
                    Picker("提前", selection: $draft.advanceNotice) {
                        ForEach(AdvanceNotice.allCases) { notice in
                            Text(notice.label).tag(notice)
                        }
                    }
                    .tint(.secondary)
                }
            }

            Divider().padding(.leading, 16)

            // 稍后提醒
            formRow(title: "稍后提醒", infoHint: true) {
                Picker("稍后提醒", selection: $draft.snoozeMinutes) {
                    Text("不推迟").tag(0)
                    Text("5 分").tag(5)
                    Text("10 分").tag(10)
                    Text("15 分").tag(15)
                    Text("30 分").tag(30)
                }
                .tint(.secondary)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    @ViewBuilder
    private var typeSpecificRows: some View {
        switch draft.type {
        case .standard:
            formRow(title: "重复") {
                Picker("重复", selection: $draft.standardRepeat) {
                    ForEach(StandardRepeatMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .tint(.secondary)
            }
            Divider().padding(.leading, 16)

            if draft.standardRepeat == .customWeekdays {
                HStack(spacing: 6) {
                    ForEach([2, 3, 4, 5, 6, 7, 1], id: \.self) { wd in
                        let selected = draft.customWeekdays.contains(wd)
                        Button {
                            if selected && draft.customWeekdays.count > 1 {
                                draft.customWeekdays.remove(wd)
                            } else {
                                draft.customWeekdays.insert(wd)
                            }
                        } label: {
                            Text(HolidayCalendar.weekdayShortChinese(wd).replacingOccurrences(of: "周", with: ""))
                                .font(.caption.bold())
                                .foregroundStyle(selected ? .white : .primary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 7)
                                .background(Circle().fill(selected ? Color.blue : Color(.systemGray5)))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                Divider().padding(.leading, 16)
            }

        case .shift:
            formRow(title: "轮班周期") {
                Picker("轮班周期", selection: Binding(
                    get: { draft.shiftCycleDays },
                    set: { newCount in updateShiftCycleLength(to: newCount) }
                )) {
                    ForEach(2...31, id: \.self) { days in
                        Text("每轮 \(days) 天").tag(days)
                    }
                }
                .tint(.secondary)
            }
            Divider().padding(.leading, 16)

            formRow(title: "开始时间") {
                DatePicker("", selection: $draft.shiftStartDate, displayedComponents: [.date])
                    .labelsHidden()
                    .environment(\.locale, Locale(identifier: "zh_CN"))
            }
            Divider().padding(.leading, 16)

        case .intervalCycle:
            formRow(title: "周期设置") {
                HStack(spacing: 6) {
                    Picker("间隔", selection: $draft.intervalDays) {
                        ForEach(1...60, id: \.self) { n in
                            Text("每 \(n)").tag(n)
                        }
                    }
                    Picker("单位", selection: $draft.intervalUnit) {
                        ForEach(IntervalUnit.allCases) { u in
                            Text(u.rawValue).tag(u)
                        }
                    }
                }
                .tint(.secondary)
            }
            Divider().padding(.leading, 16)

            formRow(title: "开始时间") {
                DatePicker("", selection: $draft.intervalStartDate, displayedComponents: [.date])
                    .labelsHidden()
                    .environment(\.locale, Locale(identifier: "zh_CN"))
            }
            Divider().padding(.leading, 16)

        case .monthly:
            if draft.calendarMode == .weekday {
                formRow(title: "响铃星期") {
                    HStack(spacing: 6) {
                        Picker("序号", selection: $draft.weekdayOrdinal) {
                            ForEach(1...4, id: \.self) { n in Text("第\(n)个").tag(n) }
                        }
                        Picker("星期", selection: $draft.weekdayTarget) {
                            ForEach(1...7, id: \.self) { wd in
                                Text(HolidayCalendar.weekdayShortChinese(wd)).tag(wd)
                            }
                        }
                    }
                    .tint(.secondary)
                }
            } else {
                formRow(title: "响铃日期") {
                    Picker("响铃日期", selection: $draft.monthDay) {
                        ForEach(1...(draft.calendarMode == .lunar ? 30 : 31), id: \.self) { d in
                            Text(draft.calendarMode == .lunar ? "农历 \(d) 日" : "\(d) 日").tag(d)
                        }
                    }
                    .tint(.secondary)
                }
            }
            Divider().padding(.leading, 16)

        case .annual:
            if draft.calendarMode == .lunar {
                formRow(title: "除夕特判(兼容廿九/三十)") {
                    YesNoPillToggle(isOn: $draft.isLunarNewYearsEve)
                }
                Divider().padding(.leading, 16)
            }

            if draft.calendarMode == .weekday {
                formRow(title: "浮动星期") {
                    HStack(spacing: 4) {
                        Picker("月", selection: $draft.annualMonth) {
                            ForEach(1...12, id: \.self) { m in Text("\(m)月").tag(m) }
                        }
                        Picker("序号", selection: $draft.weekdayOrdinal) {
                            ForEach(1...4, id: \.self) { n in Text("第\(n)个").tag(n) }
                        }
                        Picker("星期", selection: $draft.weekdayTarget) {
                            ForEach(1...7, id: \.self) { wd in
                                Text(HolidayCalendar.weekdayShortChinese(wd)).tag(wd)
                            }
                        }
                    }
                    .tint(.secondary)
                }
                Divider().padding(.leading, 16)
            } else if !(draft.calendarMode == .lunar && draft.isLunarNewYearsEve) {
                formRow(title: "年度日期") {
                    HStack(spacing: 4) {
                        Picker("月", selection: $draft.annualMonth) {
                            ForEach(1...12, id: \.self) { m in Text("\(m)月").tag(m) }
                        }
                        Picker("日", selection: $draft.annualDay) {
                            ForEach(1...(draft.calendarMode == .lunar ? 30 : 31), id: \.self) { d in
                                Text("\(d)日").tag(d)
                            }
                        }
                    }
                    .tint(.secondary)
                }
                Divider().padding(.leading, 16)

                if draft.calendarMode == .gregorian && draft.annualMonth == 2 && draft.annualDay == 29 {
                    formRow(title: "平年2月29日策略") {
                        DualOptionPillSwitch(
                            leftTitle: "28日兜底",
                            rightTitle: "仅闰年",
                            selectRight: $draft.leapFeb29StrictSkip
                        )
                    }
                    Divider().padding(.leading, 16)
                }
            }

        case .makeupWorkday, .specificDate:
            EmptyView()
        }
    }

    // MARK: - More Section (`全新闹钟模式` / `强力响铃展开项` / `关闭打开App`)

    private var moreSettingsCard: some View {
        VStack(spacing: 0) {
            formRow(
                title: "全新闹钟模式",
                trailingIcon: ("alarm.fill", draft.useAlarmKit ? .orange : .gray)
            ) {
                YesNoPillToggle(isOn: $draft.useAlarmKit)
            }

            Divider().padding(.leading, 16)

            formRow(title: "遵循个人加班/休假") {
                YesNoPillToggle(isOn: $draft.isCheckPlan)
            }

            if draft.type == .shift || draft.type == .intervalCycle || (draft.type == .standard && draft.standardRepeat != .statutoryWorkday && draft.standardRepeat != .statutoryHoliday) {
                Divider().padding(.leading, 16)
                formRow(title: "跳过法定节假日(含补班)") {
                    YesNoPillToggle(isOn: $draft.isCheckHoliday)
                }
            }

            if !draft.useAlarmKit {
                Divider().padding(.leading, 16)

                formRow(
                    title: "强力模式",
                    trailingIcon: ("bolt.fill", .yellow)
                ) {
                    YesNoPillToggle(isOn: $draft.powerMode)
                }

                Divider().padding(.leading, 16)

                HStack(spacing: 12) {
                    Text("响铃音量")
                        .font(.body)
                    Slider(value: $draft.volume, in: 1.0...10.0, step: 0.5)
                        .tint(.blue)
                    Text(String(format: "%.1f", draft.volume))
                        .font(.subheadline.monospacedDigit())
                        .frame(width: 36, alignment: .trailing)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

                Divider().padding(.leading, 16)

                formRow(title: "响铃次数") {
                    Picker("响铃次数", selection: $draft.ringCount) {
                        ForEach(1...10, id: \.self) { c in
                            Text("\(c) 次").tag(c)
                        }
                    }
                    .tint(.secondary)
                }

                Divider().padding(.leading, 16)

                formRow(title: "连续响铃") {
                    YesNoPillToggle(isOn: $draft.continuousRing)
                }

                Divider().padding(.leading, 16)

                VStack(alignment: .leading, spacing: 8) {
                    Text("文字备注")
                        .font(.body)
                    HStack {
                        Image(systemName: "plus")
                            .font(.title3)
                            .foregroundStyle(.primary)
                            .frame(width: 58, height: 58)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(Color(.systemGray4), lineWidth: 1)
                            )
                        TextField("添加闹钟文字备忘...", text: $draft.attachmentNote)
                            .font(.subheadline)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }

            if draft.type == .annual {
                Divider().padding(.leading, 16)
                formRow(title: "起始于") {
                    Picker("起始年份", selection: Binding(
                        get: { draft.startYear ?? 0 },
                        set: { draft.startYear = ($0 == 0 ? nil : $0) }
                    )) {
                        Text("请选择起始年份").tag(0)
                        let maxYear = max(2030, Calendar.current.component(.year, from: Date()) + 5)
                        ForEach((1960...maxYear).reversed(), id: \.self) { y in
                            Text("\(y) 年").tag(y)
                        }
                    }
                    .tint(.secondary)
                }
            }

            Divider().padding(.leading, 16)

            formRow(title: "关闭后打开") {
                Picker("关闭后打开", selection: $draft.launchApp) {
                    ForEach(LaunchAppOption.allCases) { opt in
                        Text(opt.rawValue).lineLimit(1).tag(opt)
                    }
                }
                .tint(.secondary)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    // MARK: - Helpers

    private func formRow<Content: View>(
        title: String,
        infoHint: Bool = false,
        trailingIcon: (String, Color)? = nil,
        @ViewBuilder trailing: () -> Content
    ) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.body)
            if infoHint {
                Image(systemName: "exclamationmark.circle")
                    .font(.subheadline)
                    .foregroundStyle(.blue)
            }
            if let trailingIcon {
                Image(systemName: trailingIcon.0)
                    .font(.subheadline)
                    .foregroundStyle(trailingIcon.1)
            }
            Spacer()
            trailing()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func updateShiftCycleLength(to newCount: Int) {
        draft.shiftCycleDays = newCount
        if draft.shiftSlots.count < newCount {
            for idx in (draft.shiftSlots.count + 1)...newCount {
                draft.shiftSlots.append(ShiftDaySlot(dayIndex: idx, isRinging: false, hour: 7, minute: 30))
            }
        } else if draft.shiftSlots.count > newCount {
            draft.shiftSlots = Array(draft.shiftSlots.prefix(newCount))
        }
    }

    private var specificDateHeaderString: String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_CN")
        df.dateFormat = "yyyy-MM-dd EEE"
        return "\(df.string(from: draft.specificDate)) \(String(format: "%02d:%02d", draft.hour, draft.minute))"
    }
}

struct ShiftSlotEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var slot: ShiftDaySlot

    private var timeBinding: Binding<Date> {
        Binding<Date>(
            get: {
                Calendar.current.date(bySettingHour: slot.hour, minute: slot.minute, second: 0, of: Date()) ?? Date()
            },
            set: { d in
                let comps = Calendar.current.dateComponents([.hour, .minute], from: d)
                slot.hour = comps.hour ?? 7
                slot.minute = comps.minute ?? 30
            }
        )
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                HStack {
                    Text("第 \(slot.dayIndex) 天是否响铃")
                        .font(.headline)
                    Spacer()
                    YesNoPillToggle(isOn: $slot.isRinging)
                }
                .padding(.horizontal, 20)
                .padding(.top, 16)

                if slot.isRinging {
                    DatePicker("", selection: timeBinding, displayedComponents: [.hourAndMinute])
                        .datePickerStyle(.wheel)
                        .labelsHidden()
                        .environment(\.locale, Locale(identifier: "en_GB"))
                        .frame(height: 160)
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: "moon.zzz.fill")
                            .font(.largeTitle)
                            .foregroundStyle(.blue)
                        Text("第 \(slot.dayIndex) 天设为休息日（不响铃）")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(height: 160)
                }

                Button {
                    dismiss()
                } label: {
                    Text("确定")
                        .font(.headline)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Capsule().fill(Color.blue))
                }
                .padding(.horizontal, 20)
                Spacer()
            }
            .navigationTitle("轮班第 \(slot.dayIndex) 天设置")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

/// 独立铃声选择与试听弹窗：点击即试听并选中，确保每次保存均可靠携带所选铃声
private struct RingtonePickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var selectedSound: String
    let volume: Double
    var onImportAudio: () -> Void

    var body: some View {
        NavigationStack {
            List {
                Section("可用铃声（点击试听并选中）") {
                    ForEach(AlarmItem.allAvailableSounds(), id: \.self) { sound in
                        Button {
                            selectedSound = sound
                            AlarmKitEngine.shared.previewSoundFile(sound, volume: volume)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: sound == AlarmItem.systemDefaultSoundName ? "bell.badge.fill" : "music.note")
                                    .foregroundStyle(selectedSound == sound ? .blue : .secondary)
                                Text(sound)
                                    .foregroundStyle(.primary)
                                Spacer()
                                if selectedSound == sound {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(.blue)
                                }
                            }
                        }
                    }
                }

                Section {
                    Button {
                        AlarmKitEngine.shared.stopAudioPreview()
                        onImportAudio()
                    } label: {
                        Label("从「文件」导入音乐铃声...", systemImage: "folder.badge.plus")
                            .foregroundStyle(.blue)
                    }
                }
            }
            .navigationTitle("选择铃声")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") {
                        AlarmKitEngine.shared.stopAudioPreview()
                        dismiss()
                    }
                    .bold()
                }
            }
            .onDisappear {
                AlarmKitEngine.shared.stopAudioPreview()
            }
        }
    }
}
