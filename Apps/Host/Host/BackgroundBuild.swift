import BackgroundTasks
import SwiftJSXAgent
import UIKit

/// Keeps the agent building when the person leaves the app (to check a message, or lock
/// the phone while it works). On iOS 26 it's a continued-processing task: the system lets
/// it run and shows it in a Live Activity (what it's making, what it's doing now, how far
/// along), where it can also be stopped. Before that, UIKit's background time: about half
/// a minute, enough for a model call in flight to come back.
@MainActor
final class BackgroundBuild {
    /// The identifiers the app may submit (Info.plist's BGTaskSchedulerPermittedIdentifiers
    /// has the prefix with `.*`); each build adds its own suffix.
    static let identifierPrefix = "at.gadg.app.build"

    private let agent: Agent
    private var title: String
    private var finished = false
    private var uikitTime = UIBackgroundTaskIdentifier.invalid
    private var watching: Task<Void, Never>?
    /// The continued-processing task, once the system starts it (iOS 26).
    private var task: AnyObject?
    /// Where the turn started in the transcript, to count its steps.
    private let start: Int

    /// Starts keeping `agent`'s turn alive in the background. Call when the turn starts
    /// (the app must be on screen) and `finish` when it ends.
    init(making name: String, agent: Agent) {
        self.agent = agent
        title = "Building \(name)"
        start = agent.transcript.count
        uikitTime = UIApplication.shared.beginBackgroundTask(withName: Self.identifierPrefix) { [weak self] in
            MainActor.assumeIsolated { self?.endUIKitTime() }
        }
        if #available(iOS 26.0, *) { submit() }
    }

    /// The turn ended: the Live Activity shows it done (or not), and the time is given back.
    func finish(_ outcome: Agent.Outcome?) {
        guard !finished else { return }
        finished = true
        watching?.cancel()
        if #available(iOS 26.0, *), let task = task as? BGContinuedProcessingTask {
            let done = outcome == .finished
            task.updateTitle(title, subtitle: done ? "Done" : outcome == nil ? "Waiting for you" : "Stopped")
            task.progress.completedUnitCount = task.progress.totalUnitCount
            task.setTaskCompleted(success: done)
        }
        task = nil
        endUIKitTime()
    }

    private func endUIKitTime() {
        guard uikitTime != .invalid else { return }
        UIApplication.shared.endBackgroundTask(uikitTime)
        uikitTime = .invalid
    }

    // MARK: iOS 26: continued processing

    @available(iOS 26.0, *)
    private func submit() {
        let identifier = "\(Self.identifierPrefix).\(UUID().uuidString.prefix(8))"
        // Registered here, for this build only (allowed any time for these tasks).
        let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { [weak self] task in
            MainActor.assumeIsolated {
                guard let task = task as? BGContinuedProcessingTask else { return }
                guard let self, !self.finished else { task.setTaskCompleted(success: true); return }
                self.run(task)
            }
        }
        guard registered else { return }
        let request = BGContinuedProcessingTaskRequest(identifier: identifier, title: title, subtitle: "Starting")
        // Now or not at all: the build is already going; started later it would be no use.
        request.strategy = .fail
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            // Too many at once, or the system is busy: UIKit's half minute is what's left.
            print("BackgroundBuild: couldn't submit \(identifier): \(error)")
        }
    }

    @available(iOS 26.0, *)
    private func run(_ task: BGContinuedProcessingTask) {
        self.task = task
        // Stopped from the Live Activity, or the system needs it back: the build stops,
        // as Stop in the app would (the conversation keeps what it did so far).
        task.expirationHandler = { [weak self] in
            Task { @MainActor in
                guard let self, !self.finished else { return }
                // Waiting on the person's answer, nothing is running: the question stays.
                if self.agent.question != nil { self.finish(nil) } else { self.agent.cancel() }
            }
        }
        let steps = Int64(agent.limits.maxSteps)
        task.progress.totalUnitCount = steps * Self.unitsPerStep
        watching = Task { [weak self] in
            var shown = ""
            while !Task.isCancelled {
                guard let self, !self.finished else { return }
                let (units, subtitle) = self.progress()
                // The system takes a task that stops moving for stuck, so it moves with the
                // work: each model call, and each thing done in one.
                task.progress.completedUnitCount = min(units, task.progress.totalUnitCount - 1)
                if subtitle != shown {
                    shown = subtitle
                    task.updateTitle(self.title, subtitle: subtitle)
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    /// Ten units a model call (the agent's steps); within one, a unit for each thing that
    /// changes in the conversation (a tool used, the reply growing), up to nine.
    private static let unitsPerStep: Int64 = 10
    private var stepsSeen = 0
    private var changesThisStep = 0
    private var lastSeen = (entries: 0, replyLength: 0)

    /// How far along the turn is, and what it's doing now (the Live Activity's subtitle).
    private func progress() -> (units: Int64, doing: String) {
        let entries = agent.transcript.dropFirst(start)
        var steps = 0
        var replyLength = 0
        var doing: String?
        for entry in entries {
            switch entry.kind {
            case .reply(let text):
                steps += 1
                replyLength = text.count
            case .activity(let text, _): doing = text
            case .status(let text, let isError): doing = isError ? "Fixing a problem" : text
            default: break
            }
        }
        if steps != stepsSeen { stepsSeen = steps; changesThisStep = 0 }
        if (entries.count, replyLength) != lastSeen {
            lastSeen = (entries.count, replyLength)
            changesThisStep += 1
        }
        let within = Int64(min(changesThisStep, Int(Self.unitsPerStep) - 1))
        if agent.question != nil { doing = "Waiting for your answer" }
        return (Int64(max(steps - 1, 0)) * Self.unitsPerStep + within, doing ?? (steps <= 1 ? "Getting started" : "Thinking"))
    }
}
