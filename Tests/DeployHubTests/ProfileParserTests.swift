import XCTest
@testable import DeployHub

final class ProfileParserTests: XCTestCase {
    private let sample = """
    <?xml version="1.0" encoding="utf-8"?>
    <publishData>
      <publishProfile profileName="demo-app - Web Deploy" publishMethod="MSDeploy" userName="$demo-app" userPWD="secret-pass" />
      <publishProfile profileName="demo-app - FTP" publishMethod="FTP" userName="demo-app\\demo-app" userPWD="ftp-pass" />
    </publishData>
    """

    func testReadsMSDeployBlock() throws {
        let profile = try ProfileParser.parse(Data(sample.utf8))
        XCTAssertEqual(profile.appName, "demo-app")
        XCTAssertEqual(profile.credentials.user, "$demo-app")
        XCTAssertEqual(profile.credentials.password, "secret-pass")
    }

    func testRejectsInvalidXML() {
        XCTAssertThrowsError(try ProfileParser.parse(Data("không phải xml".utf8)))
    }
}
