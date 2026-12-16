import XCTest
@testable import DeployHub

final class KuduVFSTests: XCTestCase {
    func testDecodesDirectoryListing() throws {
        let json = #"[{"name":"assets","mime":"inode/directory","size":0,"mtime":"2026-12-16T10:00:00Z"},{"name":"index.html","mime":"text/html","size":1024,"mtime":"2026-12-16T10:00:00Z"}]"#
        let items = try JSONDecoder().decode([VFSItem].self, from: Data(json.utf8))
        XCTAssertEqual(items.count, 2)
        XCTAssertTrue(items[0].isDirectory)
        XCTAssertFalse(items[1].isDirectory)
        XCTAssertEqual(items[1].size, 1024)
    }
}
