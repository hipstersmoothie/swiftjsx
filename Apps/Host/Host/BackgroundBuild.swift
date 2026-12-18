import BackgroundTasks
import OSLog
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
    /// Why a build went on or didn't, in Console (a phone has no other way to tell).
    private static let log = Logger(subsystem: "at.gadg.app", category: "background-build")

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
        guard registered else {
            Self.log.error("couldn't register \(identifier, privacy: .public)")
            return
        }
        let request = BGContinuedProcessingTaskRequest(identifier: identifier, title: title, subtitle: "Starting")
        // Now or not at all: the build is already going; started later it would be no use.
        request.strategy = .fail
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            // Too many at once, or the system is busy: UIKit's half minute is what's left.
            Self.log.error("couldn't submit \(identifier, privacy: .public): \(error, privacy: .public)")
        }
    }

    @available(iOS 26.0, *)
    private func run(_ task: BGContinuedProcessingTask) {
        self.task = task
        Self.log.notice("started \(task.identifier, privacy: .public)")
        // Stopped from the Live Activity, or the system needs it back: the build stops,
        // as Stop in the app would (the conversation keeps what it did so far).
        task.expirationHandler = { [weak self] in
            Task { @MainActor in
                guard let self, !self.finished else { return }
                Self.log.notice("ended by the system or the person at step \(self.agent.step), \(task.progress.completedUnitCount) of \(task.progress.totalUnitCount)")
                // Waiting on the person's answer, nothing is running: the question stays.
                if self.agent.question != nil { self.finish(nil) } else { self.agent.cancel() }
            }
        }
        task.progress.totalUnitCount = Int64(agent.limits.maxSteps) * Agent.unitsPerStep
        watching = Task { [weak self] in
            var shown = ""
            while !Task.isCancelled {
                guard let self, !self.finished else { return }
                // The system takes a task that stops moving for stuck, so it moves every second
                // the agent works (and not while it waits for an answer).
                if self.agent.question == nil {
                    task.progress.completedUnitCount = min(self.agent.progress, task.progress.totalUnitCount - 1)
                }
                let subtitle = self.doing()
                if subtitle != shown {
                    shown = subtitle
                    task.updateTitle(self.title, subtitle: subtitle)
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    /// What it's doing now (the Live Activity's subtitle).
    private func doing() -> String {
        if agent.question != nil { return "Waiting for your answer" }
        var doing: String?
        for entry in agent.transcript.dropFirst(start) {
            switch entry.kind {
            case .activity(let text, _): doing = text
            case .status(let text, let isError): doing = isError ? "Fixing a problem" : text
            default: break
            }
        }
        return doing ?? (agent.step <= 1 ? "Getting started" : "Thinking")
    }
}
