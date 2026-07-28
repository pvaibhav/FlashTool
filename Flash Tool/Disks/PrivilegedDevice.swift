//
//  PrivilegedDevice.swift
//  Flash Tool
//

import Foundation
import Security

/// Opens a raw disk device for reading and writing, which needs root.
///
/// Rather than shipping a helper tool, this asks macOS's own `authopen` — a
/// setuid binary that exists precisely "to assist with the manipulation of disk
/// devices" — to open the device and hand the file descriptor back over a UNIX
/// socket. The app itself stays unprivileged; it only ever holds the descriptor.
nonisolated enum PrivilegedDevice {

    static let authopenPath = "/usr/libexec/authopen"

    /// Returns an `O_RDWR` descriptor for `path`, prompting for an administrator
    /// password. Throws `FlashError.permissionDenied` if the user declines.
    static func open(rawDevicePath path: String, prompt: String) throws -> Int32 {
        var externalForm: AuthorizationExternalForm?
        var authorization: AuthorizationRef?
        do {
            (externalForm, authorization) = try preauthorize(path: path, prompt: prompt)
        } catch FlashError.permissionDenied {
            throw FlashError.permissionDenied          // the user cancelled — don't ask twice
        } catch {
            externalForm = nil                          // let authopen do its own prompting
        }
        // The reference has to outlive authopen: freeing it early can invalidate
        // the external form before the child gets to use it.
        defer { if let authorization { AuthorizationFree(authorization, []) } }
        return try spawnAuthopen(path: path, externalForm: externalForm)
    }

    // MARK: - Authorization

    /// Acquires the right in-process so the password dialog carries this app's
    /// name and our own explanation instead of authopen's.
    private static func preauthorize(
        path: String, prompt: String
    ) throws -> (AuthorizationExternalForm, AuthorizationRef) {
        var authorization: AuthorizationRef?
        guard AuthorizationCreate(nil, nil, [], &authorization) == errAuthorizationSuccess,
              let authorization
        else { throw FlashError.deviceOpenFailed("no authorization session") }

        var granted = false
        defer { if !granted { AuthorizationFree(authorization, []) } }

        let rightName = "sys.openfile.readwrite." + path
        var status: OSStatus = errAuthorizationInternal

        rightName.withCString { rightPointer in
            var item = AuthorizationItem(
                name: rightPointer, valueLength: 0, value: nil, flags: 0
            )
            withUnsafeMutablePointer(to: &item) { itemPointer in
                var rights = AuthorizationRights(count: 1, items: itemPointer)
                var prompt = Array(prompt.utf8)
                kAuthorizationEnvironmentPrompt.withCString { promptName in
                    prompt.withUnsafeMutableBufferPointer { promptValue in
                        var environmentItem = AuthorizationItem(
                            name: promptName,
                            valueLength: promptValue.count,
                            value: UnsafeMutableRawPointer(promptValue.baseAddress),
                            flags: 0
                        )
                        withUnsafeMutablePointer(to: &environmentItem) { environmentPointer in
                            var environment = AuthorizationEnvironment(count: 1, items: environmentPointer)
                            status = AuthorizationCopyRights(
                                authorization, &rights, &environment,
                                [.interactionAllowed, .extendRights, .preAuthorize], nil
                            )
                        }
                    }
                }
            }
        }

        if status == errAuthorizationCanceled { throw FlashError.permissionDenied }
        guard status == errAuthorizationSuccess else {
            throw FlashError.deviceOpenFailed("authorization failed (\(status))")
        }

        var form = AuthorizationExternalForm()
        guard AuthorizationMakeExternalForm(authorization, &form) == errAuthorizationSuccess else {
            throw FlashError.deviceOpenFailed("authorization could not be shared")
        }
        granted = true
        return (form, authorization)
    }

    // MARK: - authopen

    private static func spawnAuthopen(path: String, externalForm: AuthorizationExternalForm?) throws -> Int32 {
        var sockets: [Int32] = [-1, -1]
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &sockets) == 0 else {
            throw FlashError.deviceOpenFailed("socketpair: \(String(cString: strerror(errno)))")
        }
        let parentEnd = sockets[0]
        let childEnd = sockets[1]
        defer { close(parentEnd) }

        var arguments = ["-stdoutpipe"]
        if externalForm != nil { arguments.append("-extauth") }
        arguments += ["-o", String(O_RDWR), path]

        let process = Process()
        process.executableURL = URL(fileURLWithPath: authopenPath)
        process.arguments = arguments
        process.standardOutput = FileHandle(fileDescriptor: childEnd, closeOnDealloc: false)

        let input = Pipe()
        process.standardInput = input

        do {
            try process.run()
        } catch {
            close(childEnd)
            throw FlashError.deviceOpenFailed(error.localizedDescription)
        }
        close(childEnd)                     // only authopen should hold the far end

        if var form = externalForm {
            let bytes = withUnsafeBytes(of: &form) { Data($0) }
            try? input.fileHandleForWriting.write(contentsOf: bytes)
        }
        try? input.fileHandleForWriting.close()

        let descriptor = receiveDescriptor(from: parentEnd)
        process.waitUntilExit()

        guard let descriptor, descriptor >= 0 else {
            throw process.terminationStatus == 0
                ? FlashError.deviceOpenFailed("no descriptor was returned")
                : FlashError.permissionDenied
        }
        return descriptor
    }

    /// Reads a single file descriptor out of a `SCM_RIGHTS` control message.
    /// The `CMSG_*` macros aren't available to Swift, so the 12-byte `cmsghdr`
    /// plus a 4-byte payload is laid out by hand.
    private static func receiveDescriptor(from socket: Int32) -> Int32? {
        let headerSize = MemoryLayout<cmsghdr>.size          // 12
        let controlSize = headerSize + MemoryLayout<Int32>.size  // CMSG_SPACE(4) == 16
        var control = [UInt8](repeating: 0, count: controlSize)
        var payload: UInt8 = 0

        let received: Int = control.withUnsafeMutableBytes { controlBuffer in
            withUnsafeMutablePointer(to: &payload) { payloadPointer in
                var iov = iovec(iov_base: UnsafeMutableRawPointer(payloadPointer), iov_len: 1)
                return withUnsafeMutablePointer(to: &iov) { iovPointer in
                    var message = msghdr(
                        msg_name: nil, msg_namelen: 0,
                        msg_iov: iovPointer, msg_iovlen: 1,
                        msg_control: controlBuffer.baseAddress,
                        msg_controllen: socklen_t(controlSize),
                        msg_flags: 0
                    )
                    var result = recvmsg(socket, &message, 0)
                    while result < 0 && errno == EINTR {
                        result = recvmsg(socket, &message, 0)
                    }
                    return result
                }
            }
        }
        guard received >= 0 else { return nil }

        return control.withUnsafeBytes { buffer -> Int32? in
            let header = buffer.loadUnaligned(as: cmsghdr.self)
            guard header.cmsg_level == SOL_SOCKET,
                  header.cmsg_type == SCM_RIGHTS,
                  Int(header.cmsg_len) >= controlSize
            else { return nil }
            return buffer.loadUnaligned(fromByteOffset: headerSize, as: Int32.self)
        }
    }
}
