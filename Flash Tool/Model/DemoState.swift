//
//  DemoState.swift
//  Flash Tool
//
//  Debug-only launch arguments that put the interface into a state which
//  otherwise needs a real card, so screenshots, appearance checks and UI tests
//  don't have to erase anything. Compiled out of release builds.
//

#if DEBUG
import AppKit

extension AppModel {
    func applyLaunchArguments() {
        let arguments = ProcessInfo.processInfo.arguments

        if arguments.contains("-demoDarkAppearance") {
            NSApp.appearance = NSAppearance(named: .darkAqua)
        }

        if arguments.contains("-demoWriting") {
            progress = FlashProgress(
                stage: .writing,
                bytesDone: 1_200_000_000,
                totalBytes: 3_700_000_000,
                bytesPerSecond: 24_600_000,
                secondsRemaining: 102
            )
            phase = .working
        } else if arguments.contains("-demoVerifying") {
            progress = FlashProgress(
                stage: .verifying,
                bytesDone: 900_000_000,
                totalBytes: 3_700_000_000,
                bytesPerSecond: 61_000_000,
                secondsRemaining: 46
            )
            phase = .working
        } else if arguments.contains("-demoFinished") {
            summary = FlashSummary(
                diskTitle: "APPLE SD Card Reader",
                bytesWritten: 3_700_000_000,
                elapsed: 154,
                averageBytesPerSecond: 24_000_000,
                verified: true
            )
            phase = .finished
        } else if arguments.contains("-demoFailed") {
            errorMessage = FlashError.verificationFailed.errorDescription
            phase = .failed
        }
    }
}
#endif
