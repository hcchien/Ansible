import XCTest

class RunnerTests: XCTestCase {
  func testNoPassportReaderCapability() {
    let info = Bundle.main.infoDictionary
    XCTAssertNil(info?["NFCReaderUsageDescription"])
    XCTAssertNil(info?["com.apple.developer.nfc.readersession.iso7816.select-identifiers"])
  }
}
