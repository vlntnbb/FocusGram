import SwiftUI

struct SessionControls<Repost: View>: View {
    let end: Date
    let reelCount: Int
    let close, back: () -> Void
    let direct: (() -> Void)?
    let refresh: () -> Void
    let thread, locked: Bool
    let share: () -> Void
    @ViewBuilder let repost: (Bool, @escaping () -> Void) -> Repost
    @State private var expanded = false
    @AppStorage("timerPosition") private var position = 0
    @GestureState private var drag: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var animation: Animation? {
        reduceMotion ? nil : .snappy(duration: 0.22)
    }

    var body: some View {
        GeometryReader { area in
            let limit = max(0, area.size.width / 2 - 56)
            let x = min(limit, max(-limit, CGFloat(position) * limit + drag))
            VStack(spacing: 0) {
                Button {
                    withAnimation(animation) { expanded.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Text(timerInterval: Date.distantPast...end, countsDown: true)
                            .font(.system(.subheadline, design: .rounded, weight: .semibold))
                            .monospacedDigit().fixedSize()
                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 10, weight: .bold))
                    }
                    .foregroundStyle(accent)
                    .padding(.horizontal, 12).frame(height: 30)
                    .background(.black.opacity(0.82), in: Capsule())
                    .overlay(Capsule().stroke(.white.opacity(0.18), lineWidth: 0.75))
                    .shadow(color: .black.opacity(0.2), radius: 4, y: 2)
                    .frame(height: 44).contentShape(Rectangle())
                }
                .accessibilityIdentifier("sessionTimer")
                .accessibilityLabel(expanded ? "Свернуть управление" : "Показать управление")
                .accessibilityValue(Text(timerInterval: Date.distantPast...end, countsDown: true))
                .highPriorityGesture(DragGesture(minimumDistance: 10, coordinateSpace: .global)
                    .updating($drag) { value, distance, _ in distance = value.translation.width }
                    .onEnded { value in
                        let final = CGFloat(position) * limit + value.translation.width
                        withAnimation(animation) {
                            position = abs(final) < limit / 2 ? 0 : (final < 0 ? -1 : 1)
                        }
                    })
                .offset(x: x)
                if expanded {
                    if reelCount > 0 {
                        Text("Reels за сеанс · \(reelCount)").font(.caption.bold()).foregroundStyle(accent)
                            .padding(.horizontal, 12).padding(.vertical, 5).background(.black.opacity(0.9), in: Capsule())
                            .offset(x: CGFloat(position) * max(0, area.size.width / 2 - 128))
                    }
                    HStack(spacing: 2) {
                        control("chevron.left", "Назад", back)
                        control("arrow.clockwise", "Обновить", refresh)
                        if let direct { control("paperplane", "Direct", direct) }
                        if thread {
                            control(locked ? "lock.fill" : "lock.open", locked ? "Снять блокировку" : "Заблокировать чат", share)
                        } else { control("square.and.arrow.up", "Поделиться", share) }
                        Divider().frame(height: 20).overlay(.white.opacity(0.18))
                        control("xmark", "Закрыть", close)
                    }
                    .padding(.horizontal, 4)
                    .background(.black.opacity(0.9), in: Capsule())
                    .overlay(Capsule().stroke(.white.opacity(0.18), lineWidth: 0.75))
                    .shadow(color: .black.opacity(0.25), radius: 6, y: 3)
                    .offset(x: CGFloat(position) * max(0, area.size.width / 2 - 128))
                    .transition(.scale(scale: 0.9, anchor: .top).combined(with: .opacity))
                }
                repost(expanded) { expanded = false }
                    .offset(x: CGFloat(position) * max(0, area.size.width / 2 - 128))
            }
            .buttonStyle(.plain)
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .frame(maxWidth: .infinity)
        }
    }

    private func control(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(animation) { expanded = false }
            action()
        } label: {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }.accessibilityLabel(label)
    }
}
