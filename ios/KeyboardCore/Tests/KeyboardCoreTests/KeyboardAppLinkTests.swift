import Foundation
import Testing
@testable import KeyboardCore

struct KeyboardAppLinkTests {
    @Test func onlyFixedDestinationsAreAccepted() throws {
        #expect(!KeyboardAppRoute.scheme.isEmpty)
        for route in KeyboardAppRoute.allCases {
            #expect(KeyboardAppRoute(url: route.url) == route)
            #expect(route.url.query == nil)
            #expect(route.url.fragment == nil)
        }
        let scheme = KeyboardAppRoute.scheme
        for bad in ["otherapp://home", "https://home", "\(scheme)://home?text=example",
                    "\(scheme)://user@home", "\(scheme)://home#target", "\(scheme)://home/other",
                    "\(scheme)://quick-note", "\(scheme)://start-flow"] {
            let url = try #require(URL(string: bad))
            #expect(KeyboardAppRoute(url: url) == nil)
        }
    }

    @MainActor @Test func respectsDismissalAndNewerAttempts() async throws {
        let status = KeyboardAppLaunch()
        status.requested(fullAccess: false, delay: .milliseconds(20))
        status.reset()
        try await Task.sleep(for: .milliseconds(45))
        #expect(status.hint == nil)
        status.requested(fullAccess: true, delay: .seconds(5))
        status.requested(fullAccess: false, delay: .zero)
        for _ in 0..<100 where status.hint == nil { await Task.yield() }
        #expect(status.hint?.contains("Full Access") == true)
        status.reset()
        #expect(status.hint == nil)
    }
}
