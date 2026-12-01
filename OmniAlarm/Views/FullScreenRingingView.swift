import SwiftUI
import UIKit

/// 闹铃响起时打开手机展示的沉浸式全屏大屏提醒界面
/// - 自动锁定屏幕常亮（禁止自动息屏）
/// - 配合 CoreHaptics + 系统震动连续强震及无限循环铃声
/// - 底部采用高阻尼防误触「向右滑动关闭闹钟」滑轨
struct FullScreenRingingView: View {
    let alarm: AlarmItem
    var onSnooze: () -> Void
    var onStopAndOpen: () -> Void

    @State private var pulseScale: CGFloat = 1.0
    @State private var dragOffset: CGFloat = 0

    private let clockFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss"
        return df
    }()

    private let dateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_CN")
        df.dateFormat = "MM月dd日 EEEE"
        return df
    }()

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.06, green: 0.08, blue: 0.15),
                    Color(red: 0.13, green: 0.16, blue: 0.32),
                    Color(red: 0.04, green: 0.05, blue: 0.09)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            VStack(spacing: 24) {
                Spacer(minLength: 20)

                // 动态脉冲响铃图标
                ZStack {
                    Circle()
                        .fill(Color.orange.opacity(0.18))
                        .frame(width: 152, height: 152)
                        .scaleEffect(pulseScale)

                    Circle()
                        .fill(Color.orange.opacity(0.32))
                        .frame(width: 110, height: 110)

                    Image(systemName: "alarm.waves.left.and.right.fill")
                        .font(.system(size: 50, weight: .bold))
                        .foregroundStyle(.orange)
                }

                // 超大号实时时钟
                TimelineView(.periodic(from: .now, by: 1.0)) { context in
                    VStack(spacing: 8) {
                        Text(clockFormatter.string(from: context.date))
                            .font(.system(size: 64, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.white)

                        Text("\(dateFormatter.string(from: context.date)) · \(HolidayCalendar.lunarFullDescription(for: context.date))")
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.76))
                    }
                }

                // 闹钟标题、备注卡片与强震状态标签
                VStack(spacing: 12) {
                    Text(alarm.displayTitle)
                        .font(.system(size: 30, weight: .bold))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)

                    if !alarm.attachmentNote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(alarm.attachmentNote)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.white.opacity(0.92))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 10)
                            .background(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(Color.white.opacity(0.12))
                            )
                            .padding(.horizontal, 28)
                    }

                    HStack(spacing: 8) {
                        Label(alarm.type.rawValue, systemImage: alarm.type.iconName)
                        Text("·")
                        Label("Taptic 满血强震 + 持续响铃", systemImage: "iphone.radiowaves.left.and.right")
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(Color.orange.opacity(0.16)))
                }

                Spacer()

                // 底部贪睡按钮 + 防迷糊「向右滑动关闭」滑轨
                VStack(spacing: 16) {
                    if alarm.snoozeMinutes > 0 {
                        Button(action: onSnooze) {
                            Label("稍后提醒（\(alarm.snoozeMinutes) 分钟）", systemImage: "zzz")
                                .font(.headline)
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 16)
                                .background(
                                    Capsule()
                                        .fill(Color.white.opacity(0.16))
                                        .overlay(Capsule().stroke(Color.white.opacity(0.28), lineWidth: 1))
                                )
                        }
                        .buttonStyle(.plain)
                    }

                    slideToStopControl
                }
                .padding(.horizontal, 26)
                .padding(.bottom, 36)
            }
        }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            withAnimation(.easeInOut(duration: 0.85).repeatForever(autoreverses: true)) {
                pulseScale = 1.2
            }
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

    private var slideToStopControl: some View {
        GeometryReader { geo in
            let trackHeight: CGFloat = 66
            let knobSize: CGFloat = 56
            let maxDrag = max(1, geo.size.width - knobSize - 10)
            let labelText = alarm.launchApp == .none
                ? "向右滑动关闭闹钟"
                : "滑动关闭并打开\(alarm.launchApp.rawValue)"

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.14))
                    .overlay(
                        Capsule()
                            .stroke(Color.orange.opacity(0.55), lineWidth: 1.2)
                    )

                Text(labelText)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.white.opacity(max(0.15, 1.0 - Double(dragOffset / maxDrag))))
                    .frame(maxWidth: .infinity)
                    .padding(.leading, 28)

                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Color.orange, Color(red: 1.0, green: 0.75, blue: 0.28)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: knobSize, height: knobSize)
                    .shadow(color: .orange.opacity(0.5), radius: 8, y: 3)
                    .overlay {
                        Image(systemName: "chevron.right.2")
                            .font(.title3.bold())
                            .foregroundStyle(.black)
                    }
                    .offset(x: 5 + dragOffset)
                    .gesture(
                        DragGesture()
                            .onChanged { value in
                                dragOffset = min(maxDrag, max(0, value.translation.width))
                            }
                            .onEnded { _ in
                                if dragOffset > maxDrag * 0.74 {
                                    let gen = UINotificationFeedbackGenerator()
                                    gen.notificationOccurred(.success)
                                    dragOffset = maxDrag
                                    onStopAndOpen()
                                } else {
                                    withAnimation(.spring(response: 0.32, dampingFraction: 0.78)) {
                                        dragOffset = 0
                                    }
                                }
                            }
                    )
            }
            .frame(height: trackHeight)
        }
        .frame(height: 66)
    }
}
