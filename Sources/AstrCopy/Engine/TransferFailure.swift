import Foundation

enum TransferFailure {
    static func posix(_ error: Error) -> POSIXErrorCode? {
        var current: NSError? = error as NSError
        for _ in 0...4 {
            guard let item = current else { break }
            if item.domain == NSPOSIXErrorDomain { return POSIXErrorCode(rawValue: Int32(clamping: item.code)) }
            if item.domain == NSCocoaErrorDomain {
                if item.code == NSFileWriteOutOfSpaceError { return .ENOSPC }
                if item.code == NSFileNoSuchFileError || item.code == NSFileReadNoSuchFileError { return .ENOENT }
            }
            current = item.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return nil
    }

    static func connection(_ error: Error) -> Bool {
        guard let code = posix(error) else { return false }
        return [
            .EIO, .ESTALE, .ENOTCONN, .ETIMEDOUT, .ENXIO, .ENETDOWN, .ENETUNREACH,
            .EHOSTDOWN, .EHOSTUNREACH, .ENODEV, .ECONNRESET, .ECONNABORTED, .EPIPE,
        ]
        .contains(code)
    }

    static func space(_ error: Error) -> Bool {
        guard let code = posix(error) else { return false }
        return code == .ENOSPC || code == .EDQUOT
    }

    static func shouldStop(_ error: Error, external: Bool) -> Bool {
        space(error) || connection(error) || (external && posix(error) == .ENOENT)
    }
}
