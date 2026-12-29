import ActivityKit
import Foundation

@MainActor
final class LiveTimer {
    private typealias Timer = ActivityKit.Activity<TimerAttributes>
    private var running: Timer?

    static func removeExpired(except deadline: Date?) {
        for timer in Timer.activities where timer.content.state.end != deadline || timer.content.state.end <= Date() {
            Task { await timer.end(nil, dismissalPolicy: .immediate) }
        }
    }

    func show(end: Date) throws {
        guard ActivityAuthorizationInfo().areActivitiesEnabled, end > .now else { return }
        let content = ActivityContent(state: TimerAttributes.ContentState(end: end), staleDate: end)
        if let current = running ?? Timer.activities.first(where: { $0.content.state.end == end }) {
            running = current
            Task { await current.update(content) }
        } else {
            running = try Timer.request(attributes: TimerAttributes(start: .now), content: content, pushType: nil)
        }
    }

    func stop() {
        guard let current = running else { return }
        running = nil
        Task { await current.end(nil, dismissalPolicy: .immediate) }
    }
}
