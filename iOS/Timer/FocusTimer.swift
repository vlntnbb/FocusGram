import ActivityKit
import SwiftUI
import WidgetKit

@main
struct FocusTimer: Widget {
    private let mint = Color(red: 0.55, green: 0.97, blue: 0.74)

    private func time(_ context: ActivityViewContext<TimerAttributes>) -> some View {
        Text(timerInterval: context.attributes.start...max(context.attributes.start, context.state.end),
             countsDown: true).monospacedDigit().multilineTextAlignment(.trailing)
    }

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TimerAttributes.self) { context in
            VStack(spacing: 10) {
                HStack {
                    Label("FocusGram", systemImage: "hourglass").font(.headline)
                    Spacer()
                    if context.isStale { Text("Время вышло") }
                    else { time(context).font(.title2.bold()).foregroundStyle(mint) }
                }
                if !context.isStale {
                    ProgressView(timerInterval: context.attributes.start...max(context.attributes.start, context.state.end),
                                 countsDown: true).labelsHidden().tint(mint)
                }
            }.foregroundStyle(.white).padding(18)
                .activityBackgroundTint(Color(red: 0.025, green: 0.12, blue: 0.105))
                .activitySystemActionForegroundColor(mint)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Label("FocusGram", systemImage: "hourglass").foregroundStyle(mint) }
                DynamicIslandExpandedRegion(.trailing) { time(context).font(.headline) }
                DynamicIslandExpandedRegion(.bottom) {
                    ProgressView(timerInterval: context.attributes.start...max(context.attributes.start, context.state.end),
                                 countsDown: true).labelsHidden().tint(mint)
                }
            } compactLeading: {
                Image(systemName: "hourglass").foregroundStyle(mint)
            } compactTrailing: {
                time(context).frame(width: 50).foregroundStyle(mint)
            } minimal: {
                Image(systemName: "hourglass").foregroundStyle(mint)
            }
        }
    }
}
