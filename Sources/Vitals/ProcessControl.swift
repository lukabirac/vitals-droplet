//
//  ProcessControl.swift
//  Vitals
//
//  Quit and Restart from the breakdown's app list. An app is asked to quit
//  the way the Dock asks it (NSRunningApplication.terminate), so it still
//  offers to save its documents. A bare process (a command-line tool) gets
//  SIGTERM, after Droppy's own confirmation, since it has nowhere to ask.
//

import AppKit
import DroppyKit
import Foundation

@MainActor
enum ProcessControl {
    /// Asks the app, or the processes, to quit. Returns whether anything
    /// was asked.
    @discardableResult
    static func quit(_ app: AppUsage) -> Bool {
        guard app.canQuit else { return false }
        if let bundle = app.appBundle {
            let running = runningApps(at: bundle)
            if !running.isEmpty {
                running.forEach { $0.terminate() }
                return true
            }
        }
        // No app to ask: a tool, or a helper whose app is gone. Confirm,
        // because a terminated process cannot save anything.
        let confirmed = DropletConfirmationDialog.present(
            title: "Stop \(app.name)?",
            message: app.pids.count == 1
                ? "The process stops right away. Anything it has not saved is lost."
                : "Its \(app.pids.count) processes stop right away. Anything they have not saved is lost.",
            confirmTitle: "Stop",
            symbol: "xmark.circle"
        )
        guard confirmed else { return false }
        let ownPID = getpid()
        for pid in app.pids where pid != ownPID {
            kill(pid, SIGTERM)
        }
        return true
    }

    /// Quits the app, waits for it to be gone, and opens it again.
    static func restart(_ app: AppUsage) async {
        guard app.canRestart, let bundle = app.appBundle else { return }
        let running = runningApps(at: bundle)
        running.forEach { $0.terminate() }

        // Up to a minute, so an app that asks to save can be answered.
        let deadline = Date().addingTimeInterval(60)
        while Date() < deadline, running.contains(where: { !$0.isTerminated }) {
            try? await Task.sleep(for: .milliseconds(250))
            if Task.isCancelled { return }
        }
        guard running.allSatisfy(\.isTerminated) else { return }

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        _ = try? await NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: bundle), configuration: configuration)
    }

    private static func runningApps(at bundle: String) -> [NSRunningApplication] {
        let ownPID = getpid()
        return NSWorkspace.shared.runningApplications.filter {
            $0.bundleURL?.path == bundle && $0.processIdentifier != ownPID
        }
    }
}
