//
//  Formatting.swift
//  Flash Tool
//

import Foundation

/// The handful of number-to-text conversions the interface needs.
nonisolated enum Format {

    static func size(_ bytes: UInt64) -> String {
        bytes.formatted(.byteCount(style: .file))
    }

    static func speed(_ bytesPerSecond: Double) -> String {
        guard bytesPerSecond.isFinite, bytesPerSecond >= 1 else { return "—" }
        return UInt64(bytesPerSecond).formatted(.byteCount(style: .file)) + "/s"
    }

    /// "less than a minute left", "about 3 min left", "about 1 hr 12 min left"
    static func remaining(_ seconds: Double?) -> String {
        guard let seconds, seconds.isFinite, seconds >= 0 else { return "estimating time…" }
        if seconds < 60 { return "less than a minute left" }
        let minutes = Int((seconds / 60).rounded())
        if minutes < 60 { return "about \(minutes) min left" }
        let hours = minutes / 60
        let rest = minutes % 60
        return rest == 0 ? "about \(hours) hr left" : "about \(hours) hr \(rest) min left"
    }

    /// Same estimate, worded for VoiceOver rather than for a status line.
    static func spokenRemaining(_ seconds: Double?) -> String {
        guard let seconds, seconds.isFinite, seconds >= 0 else { return "estimating time remaining" }
        if seconds < 60 { return "less than a minute remaining" }
        let minutes = Int((seconds / 60).rounded())
        if minutes < 60 { return "about \(minutes) minute\(minutes == 1 ? "" : "s") remaining" }
        let hours = minutes / 60
        let rest = minutes % 60
        let hourText = "about \(hours) hour\(hours == 1 ? "" : "s")"
        return rest == 0 ? "\(hourText) remaining" : "\(hourText) \(rest) minutes remaining"
    }

    /// "48s", "3m 07s"
    static func duration(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        let minutes = total / 60
        let rest = total % 60
        return minutes == 0 ? "\(rest)s" : String(format: "%dm %02ds", minutes, rest)
    }
}

/// Turns a stream of byte counts into a smoothed speed and a time estimate.
nonisolated struct RateMeter {
    private let started = RateMeter.now()
    private var lastTime: Double
    private var lastBytes: UInt64 = 0
    private var smoothed: Double = 0

    init() {
        lastTime = started
    }

    static func now() -> Double {
        Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000
    }

    var elapsed: Double { RateMeter.now() - started }

    /// Feeds the running total and returns the smoothed speed in bytes/second.
    mutating func update(totalBytes: UInt64) -> Double {
        let time = RateMeter.now()
        let interval = time - lastTime
        guard interval > 0.05 else { return smoothed }
        let instant = Double(totalBytes - lastBytes) / interval
        smoothed = smoothed == 0 ? instant : (0.8 * smoothed + 0.2 * instant)
        lastTime = time
        lastBytes = totalBytes
        return smoothed
    }

    func secondsRemaining(done: UInt64, total: UInt64) -> Double? {
        guard smoothed > 0, total > done else { return nil }
        return Double(total - done) / smoothed
    }

    func averageSpeed(bytes: UInt64) -> Double {
        let seconds = elapsed
        return seconds > 0 ? Double(bytes) / seconds : 0
    }
}
