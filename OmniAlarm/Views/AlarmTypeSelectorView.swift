import SwiftUI

struct AlarmTypeSelectorView: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var store: AlarmStore
    let highlightedType: AlarmType
    let showDontPopAgainToggle: Bool
    var onSelectType: (AlarmType) -> Void

    @State private var dontPopNextTime: Bool = false

    var body: some View {
        VStack(spacing: 0) {
            topBar

            ScrollView {
                VStack(spacing: 12) {
                    ForEach(AlarmType.allCases) { type in
                        typeCard(type)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 32)
            }
            .background(Color(.systemGroupedBackground))
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .onAppear {
            dontPopNextTime = store.settings.skipTypePickerOnAdd
        }
    }

    // MARK: - Top Navigation Bar (`←` | `闹钟类型` | `☐ 下次不弹出`)

    private var topBar: some View {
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

            Text("闹钟类型")
                .font(.headline)

            Spacer()

            if showDontPopAgainToggle {
                Button {
                    withAnimation(.snappy(duration: 0.18)) {
                        dontPopNextTime.toggle()
                        store.settings.skipTypePickerOnAdd = dontPopNextTime
                        store.persistAndSync(createBackupSnapshot: false)
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: dontPopNextTime ? "checkmark.square.fill" : "square")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.blue)
                        Text("下次不弹出")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(
                        Capsule()
                            .fill(Color(.systemBackground))
                            .shadow(color: .black.opacity(0.08), radius: 4, y: 2)
                    )
                }
                .buttonStyle(.plain)
            } else {
                Color.clear.frame(width: 40, height: 40)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color(.systemGroupedBackground))
    }

    // MARK: - Illustrated Card Row

    private func typeCard(_ type: AlarmType) -> some View {
        let isSelected = (type == highlightedType)

        return Button {
            store.settings.lastSelectedAlarmType = type
            if showDontPopAgainToggle {
                store.settings.skipTypePickerOnAdd = dontPopNextTime
            }
            store.persistAndSync(createBackupSnapshot: false)
            onSelectType(type)
        } label: {
            ZStack(alignment: .topTrailing) {
                HStack(spacing: 14) {
                    AlarmTypeIllustrationIcon(type: type)
                        .frame(width: 58, height: 58)

                    VStack(alignment: .leading, spacing: 5) {
                        Text(type.rawValue)
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(.primary)

                        Text(type.selectorSubtitle)
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .lineSpacing(2)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 4)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 15)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(
                            isSelected
                            ? Color(red: 0.85, green: 0.90, blue: 0.99)
                            : Color(.secondarySystemGroupedBackground)
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(isSelected ? Color.blue.opacity(0.28) : Color.clear, lineWidth: 1)
                )

                if isSelected {
                    Text("选择")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 4)
                        .background(
                            UnevenRoundedRectangle(
                                topLeadingRadius: 0,
                                bottomLeadingRadius: 12,
                                bottomTrailingRadius: 0,
                                topTrailingRadius: 18,
                                style: .continuous
                            )
                            .fill(Color(red: 0.25, green: 0.49, blue: 0.88))
                        )
                }
            }
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 7 大闹钟类型拟物彩绘风格矢量图标组件

struct AlarmTypeIllustrationIcon: View {
    let type: AlarmType

    var body: some View {
        switch type {
        case .standard:
            // 红耳双铃蓝色圆盘闹钟
            ZStack {
                HStack(spacing: 24) {
                    Capsule()
                        .fill(LinearGradient(colors: [.red, .pink], startPoint: .top, endPoint: .bottom))
                        .frame(width: 14, height: 9)
                        .rotationEffect(.degrees(-28))
                    Capsule()
                        .fill(LinearGradient(colors: [.red, .pink], startPoint: .top, endPoint: .bottom))
                        .frame(width: 14, height: 9)
                        .rotationEffect(.degrees(28))
                }
                .offset(y: -20)

                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Color(red: 0.30, green: 0.56, blue: 0.98), Color(red: 0.16, green: 0.38, blue: 0.86)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 48, height: 48)
                    .shadow(color: .blue.opacity(0.25), radius: 4, y: 3)

                Circle()
                    .fill(Color.white.opacity(0.95))
                    .frame(width: 34, height: 34)

                Image(systemName: "clock.fill")
                    .font(.system(size: 34))
                    .foregroundStyle(Color(red: 0.22, green: 0.47, blue: 0.94))
                    .overlay {
                        Circle().fill(Color.orange).frame(width: 6, height: 6)
                    }
            }

        case .shift:
            // 排班绿格日历 + 左下蓝钟
            ZStack(alignment: .bottomLeading) {
                VStack(spacing: 0) {
                    Rectangle()
                        .fill(Color(red: 0.42, green: 0.56, blue: 0.96))
                        .frame(height: 11)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 3), spacing: 2) {
                        ForEach(0..<6, id: \.self) { i in
                            RoundedRectangle(cornerRadius: 2)
                                .fill(i < 4 ? Color.green.opacity(0.75) : Color.gray.opacity(0.25))
                                .frame(height: 7)
                        }
                    }
                    .padding(5)
                    .background(Color.white)
                }
                .frame(width: 42, height: 42)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                .shadow(color: .indigo.opacity(0.2), radius: 4, y: 2)
                .offset(x: 6, y: -3)

                ZStack {
                    Circle()
                        .fill(Color(red: 0.22, green: 0.46, blue: 0.92))
                        .frame(width: 24, height: 24)
                    Image(systemName: "clock.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(.white)
                }
                .offset(x: 1, y: -1)
            }

        case .specificDate:
            // 蓝青色秒表计时器 + 顶部橙色按键
            ZStack {
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color.orange)
                    .frame(width: 10, height: 7)
                    .offset(y: -24)

                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Color(red: 0.26, green: 0.52, blue: 0.98), Color(red: 0.20, green: 0.38, blue: 0.88)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 46, height: 46)
                    .shadow(color: .blue.opacity(0.24), radius: 4, y: 3)

                Circle()
                    .fill(Color(red: 0.24, green: 0.86, blue: 0.82))
                    .frame(width: 32, height: 32)

                Image(systemName: "stopwatch.fill")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(.white)
            }

        case .intervalCycle:
            // 金沙蓝盖漏斗沙漏
            ZStack {
                Circle()
                    .fill(Color.blue.opacity(0.10))
                    .frame(width: 50, height: 50)
                Image(systemName: "hourglass")
                    .font(.system(size: 34, weight: .semibold))
                    .foregroundStyle(
                        LinearGradient(
                            colors: [Color(red: 0.35, green: 0.62, blue: 0.98), Color.orange, Color.yellow],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .rotationEffect(.degrees(12))
                    .shadow(color: .orange.opacity(0.25), radius: 3, y: 2)
            }

        case .makeupWorkday:
            // 蓝色日程记事本 + 右下时钟徽章
            ZStack(alignment: .bottomTrailing) {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color(red: 0.30, green: 0.64, blue: 0.98), Color(red: 0.18, green: 0.48, blue: 0.90)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 38, height: 46)
                    .overlay(alignment: .leading) {
                        VStack(spacing: 6) {
                            ForEach(0..<3, id: \.self) { _ in
                                Capsule().fill(Color.white.opacity(0.85)).frame(width: 16, height: 3)
                            }
                        }
                        .padding(.leading, 10)
                    }
                    .offset(x: -4, y: -2)

                ZStack {
                    Circle()
                        .fill(Color.white)
                        .frame(width: 24, height: 24)
                    Image(systemName: "clock.badge.checkmark.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(Color(red: 0.16, green: 0.48, blue: 0.92))
                }
                .offset(x: -2, y: -1)
            }

        case .annual:
            // 20XX 纪念日台历
            VStack(spacing: 0) {
                Rectangle()
                    .fill(
                        LinearGradient(
                            colors: [Color(red: 0.30, green: 0.60, blue: 0.98), Color(red: 0.38, green: 0.46, blue: 0.95)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(height: 13)
                Text("20XX")
                    .font(.system(size: 11, weight: .heavy, design: .rounded))
                    .foregroundStyle(Color(red: 0.24, green: 0.48, blue: 0.94))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(red: 0.93, green: 0.94, blue: 1.0))
            }
            .frame(width: 46, height: 44)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .shadow(color: .indigo.opacity(0.2), radius: 4, y: 2)

        case .monthly:
            // 金色弯月星辰月历
            ZStack(alignment: .topTrailing) {
                VStack(spacing: 0) {
                    Rectangle()
                        .fill(Color(red: 0.26, green: 0.54, blue: 0.96))
                        .frame(height: 13)
                    HStack(spacing: 4) {
                        Circle().fill(Color.indigo.opacity(0.25)).frame(width: 6, height: 6)
                        Circle().fill(Color.indigo.opacity(0.25)).frame(width: 6, height: 6)
                        Circle().fill(Color.indigo.opacity(0.45)).frame(width: 6, height: 6)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(red: 0.93, green: 0.94, blue: 1.0))
                }
                .frame(width: 44, height: 42)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .shadow(color: .indigo.opacity(0.2), radius: 4, y: 2)
                .offset(x: -2, y: 3)

                Image(systemName: "moon.stars.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(
                        LinearGradient(colors: [.yellow, .orange], startPoint: .topLeading, endPoint: .bottomTrailing)
                    )
                    .shadow(color: .orange.opacity(0.35), radius: 2, y: 1)
            }
        }
    }
}
