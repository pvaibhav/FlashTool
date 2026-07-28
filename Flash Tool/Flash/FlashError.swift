//
//  FlashError.swift
//  Flash Tool
//

import Foundation

nonisolated enum FlashError: LocalizedError, Equatable {
    case unsupportedFile(String)
    case noImageInArchive
    case unreadableArchive(String)
    case corruptArchive
    case unreadableImage(Int32)
    case imageTooLarge(image: UInt64, disk: UInt64)
    case diskNotEligible
    case diskGone
    case unmountFailed(String)
    case ejectFailed(String)
    case permissionDenied
    case deviceOpenFailed(String)
    case deviceBusy
    case writeFailed(Int32)
    case readFailed(Int32)
    case verificationFailed
    case cancelled

    var errorDescription: String? {
        switch self {
        case .unsupportedFile(let name):
            return "“\(name)” isn’t a disk image. Choose an .img file or a .zip containing one."
        case .noImageInArchive:
            return "That .zip doesn’t contain a disk image (.img)."
        case .unreadableArchive(let reason):
            return "The .zip file couldn’t be read: \(reason)"
        case .corruptArchive:
            return "The .zip file is damaged — its contents failed the built-in checksum. Try downloading it again."
        case .unreadableImage(let code):
            return "The image file couldn’t be read (\(String(cString: strerror(code))))."
        case .imageTooLarge(let image, let disk):
            return "The image is \(Format.size(image)) but the card only holds \(Format.size(disk))."
        case .diskNotEligible:
            return "That disk is no longer a safe target. Nothing was written."
        case .diskGone:
            return "The card was removed."
        case .unmountFailed(let reason):
            return "The card couldn’t be unmounted: \(reason)"
        case .ejectFailed(let reason):
            return "Writing finished, but the card couldn’t be ejected: \(reason)"
        case .permissionDenied:
            return "Permission to write to the card wasn’t granted."
        case .deviceOpenFailed(let reason):
            return "The card couldn’t be opened for writing: \(reason)"
        case .deviceBusy:
            return "The card is in use by macOS. Try again in a moment."
        case .writeFailed(let code):
            return "Writing failed (\(String(cString: strerror(code))))."
        case .readFailed(let code):
            return "Reading the card back failed (\(String(cString: strerror(code))))."
        case .verificationFailed:
            return "Verification failed — the card didn’t read back what was written. It may be faulty or counterfeit."
        case .cancelled:
            return "Flashing was cancelled. The card is only partly written and won’t work until it’s flashed again."
        }
    }

    /// Turns an errno into the friendliest error we have.
    static func fromWriteErrno(_ code: Int32) -> FlashError {
        switch code {
        case EBUSY: return .deviceBusy
        case ENXIO, ENODEV, EIO: return .diskGone
        default: return .writeFailed(code)
        }
    }
}
