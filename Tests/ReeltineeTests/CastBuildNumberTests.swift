#if os(iOS)
import XCTest

/// The Google Cast SDK turns the app's build number (CFBundleVersion, not the
/// version) into an integer when it first finds a Cast device on the network,
/// and aborts the app with an assertion if any dot-separated part has more than
/// six digits ("Your Major version number (…) does not fit into 6 digits").
/// TestFlight build 20261201.1635 crashed that way on an iPhone as the
/// AirPlay and Cast menu was opened.
///
/// scripts/test.sh stamps the test build with scripts/build-number.sh, the
/// number release archives get, so this runs the SDK's own routine on it.
final class CastBuildNumberTests: XCTestCase {
    func testTheCastSDKAcceptsTheBuildNumber() throws {
        let build = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String)
        // The routine Cast calls (GCKCastIosSdkRegistrationServiceImpl). If an SDK
        // update renames it, find its replacement before dropping this test.
        let util: AnyClass = try XCTUnwrap(NSClassFromString("PHTPhenotypeUtil"),
                                           "Google Cast's PHTPhenotypeUtil is gone")
        let selector = NSSelectorFromString("appVersionAsIntegerWithStandardWidth")
        let method = try XCTUnwrap(class_getClassMethod(util, selector),
                                   "PHTPhenotypeUtil has no appVersionAsIntegerWithStandardWidth")
        typealias Fn = @convention(c) (AnyClass, Selector) -> Int64
        let versionCode = unsafeBitCast(method_getImplementation(method), to: Fn.self)(util, selector)
        XCTAssertGreaterThan(versionCode, 0, "build \(build)")
    }

    func testEveryPartOfTheBuildNumberFitsSixDigits() throws {
        let build = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String)
        let parts = build.split(separator: ".", omittingEmptySubsequences: false)
        XCTAssert((1...3).contains(parts.count), "build \(build)")
        for part in parts {
            let value = try XCTUnwrap(Int(part), "build \(build)")
            XCTAssertLessThan(value, 1_000_000, "build \(build): \(part) has more than six digits")
        }
    }
}
#endif
