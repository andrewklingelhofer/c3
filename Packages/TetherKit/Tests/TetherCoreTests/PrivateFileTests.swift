#if os(macOS)
import XCTest
import TetherCore

final class PrivateFileTests: XCTestCase {
    func testOwnerOnlyOnCreateAndReplace() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: dir) }
        let path = dir.appendingPathComponent("state").path
        for value in ["first", "second"] {
            try PrivateFile.write(Data(value.utf8), to: path)
            let attrs = try fm.attributesOfItem(atPath: path)
            XCTAssertEqual(attrs[.posixPermissions] as? Int, 0o600)
            XCTAssertEqual(fm.contents(atPath: path), Data(value.utf8))
            try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: path)
        }
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: dir.path), ["state"])
    }
}
#endif
