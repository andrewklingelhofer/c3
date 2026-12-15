#if os(macOS)
import Darwin
import Foundation

/// For CLI identity files and Debug pairing exports. Keep permissions private from the first byte.
public enum PrivateFile {
    public static func write(_ data: Data, to path: String) throws {
        var template = Array((path + ".XXXXXX").utf8CString)
        let fd = mkstemp(&template)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let temporary = String(cString: template)
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { unlink(temporary) }
        try handle.write(contentsOf: data)
        try handle.close()
        guard rename(temporary, path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }
}
#endif
