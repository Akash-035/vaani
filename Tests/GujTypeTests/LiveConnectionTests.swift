import XCTest
@testable import GujType

final class LiveConnectionTests: XCTestCase {
    func testHandshakeFailuresIdentifyConnectionRatherThanMicrophone() {
        let error = NSError(domain: NSURLErrorDomain, code: NSURLErrorBadServerResponse)
        XCTAssertTrue(LiveConnectionError.message(status: 401, underlying: error).contains("session expired"))
        XCTAssertTrue(LiveConnectionError.message(status: 429, underlying: error).contains("another active dictation"))
        XCTAssertTrue(LiveConnectionError.message(status: 404, underlying: error).contains("realtime route"))
        XCTAssertTrue(LiveConnectionError.message(status: nil, underlying: error).contains("handshake rejected"))
    }
}
