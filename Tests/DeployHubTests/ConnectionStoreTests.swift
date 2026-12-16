import XCTest
@testable import DeployHub

final class ConnectionStoreTests: XCTestCase {
    private func tempFile() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("deployhub-test-\(UUID().uuidString)/connections.json")
    }

    func testLegacyFlatListLoadsAsConnections() throws {
        let file = tempFile()
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"[{"id":"a1","name":"Dev","appName":"demo-app"}]"#.utf8).write(to: file)

        let store = ConnectionStore(fileURL: file)
        XCTAssertEqual(store.roots.count, 1)
        XCTAssertEqual(store.roots[0].kind, .connection)
        XCTAssertEqual(store.roots[0].appName, "demo-app")
    }

    func testNestedFoldersAndPath() throws {
        let store = ConnectionStore(fileURL: tempFile())
        let company = try store.addFolder(name: "Viags", parentId: nil)
        let project = try store.addFolder(name: "Center", parentId: company.id)
        let env = try store.addFolder(name: "Dev", parentId: project.id)

        XCTAssertEqual(store.path(to: env.id).map(\.name), ["Viags", "Center", "Dev"])
        XCTAssertNil(store.node(id: "missing"))
    }

    func testRenameAndDeleteSubtree() throws {
        let store = ConnectionStore(fileURL: tempFile())
        let company = try store.addFolder(name: "Viags", parentId: nil)
        let project = try store.addFolder(name: "Center", parentId: company.id)

        try store.rename(id: project.id, to: "Center v2")
        XCTAssertEqual(store.node(id: project.id)?.name, "Center v2")

        try store.delete(id: company.id)
        XCTAssertTrue(store.roots.isEmpty)
    }

    func testEmptyNameRejected() {
        let store = ConnectionStore(fileURL: tempFile())
        XCTAssertThrowsError(try store.addFolder(name: "   ", parentId: nil))
    }
}
