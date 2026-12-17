import Security
import XCTest

/// Escape u prozoru za PIN nije greška: macOS ga javlja kao LocalAuthentication -2 (ili
/// errSecUserCanceled), i to mora da postane `.cancelled`, a ne crveno "Prijava neće raditi".
final class CardSelfTestTests: XCTestCase {

    private func error(_ domain: String, _ code: Int) -> CFError {
        NSError(domain: domain, code: code) as CFError
    }

    func testLocalAuthenticationUserCancelIsCancelled() {
        XCTAssertEqual(CardSelfTest.describe(error("com.apple.LocalAuthentication", -2), step: "x"), .cancelled)
    }

    func testLocalAuthenticationSystemAndAppCancelAreCancelled() {
        XCTAssertEqual(CardSelfTest.describe(error("com.apple.LocalAuthentication", -4), step: "x"), .cancelled)
        XCTAssertEqual(CardSelfTest.describe(error("com.apple.LocalAuthentication", -9), step: "x"), .cancelled)
    }

    func testSecurityUserCanceledIsCancelled() {
        XCTAssertEqual(CardSelfTest.describe(error(NSOSStatusErrorDomain, Int(errSecUserCanceled)), step: "x"), .cancelled)
    }

    func testWrongPINStaysAFailure() {
        guard case .failed = CardSelfTest.describe(error(NSOSStatusErrorDomain, Int(errSecAuthFailed)), step: "x") else {
            return XCTFail("pogrešan PIN mora ostati greška")
        }
    }

    func testOtherLocalAuthenticationErrorsStayFailures() {
        guard case .failed = CardSelfTest.describe(error("com.apple.LocalAuthentication", -1), step: "x") else {
            return XCTFail("neuspela autentifikacija nije otkazivanje")
        }
    }
}
