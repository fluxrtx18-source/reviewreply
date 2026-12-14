// StoreKitDebugSession.swift
// DEBUG-only helper — compiled in Debug only, never ships in Release.
//
// ┌─ Simulator ──────────────────────────────────────────────────────────────┐
// │ iOS 26+ Xcode launch:       scheme injects .storekit → no-op ✓          │
// │ iOS 26+ home-screen launch: XCTest.framework absent from iOS 26 runtime  │
// │                             → SKTestSession skipped (would dyld_crash)   │
// │                             → Use Xcode Run (⌘R) instead                │
// │ iOS 17/18 home-screen:      SKTestSession activates bundled .storekit ✓  │
// └──────────────────────────────────────────────────────────────────────────┘
// ┌─ Physical device ─────────────────────────────────────────────────────────┐
// │ SKTestSession is NOT supported outside XCTest infrastructure.             │
// │ configure() is a no-op; StoreKit uses the real sandbox automatically.    │
// │ To test: Settings → App Store → Sandbox Account (App Store Connect ID).  │
// └──────────────────────────────────────────────────────────────────────────┘
//
// The SKTestSession object MUST be retained — StoreKit reverts to the real
// sandbox the moment the session deallocates.

#if DEBUG
import Foundation
import StoreKitTest

final class StoreKitDebugSession: @unchecked Sendable {

    static let shared = StoreKitDebugSession()
    private var session: SKTestSession?
    private init() {}

    func configure() {
#if targetEnvironment(simulator)
        // iOS 26+ simulator: XCTest.framework is absent from the runtime dyld cache.
        // StoreKitTest.framework has a hard (non-weak) dependency on XCTest.framework —
        // calling ANY StoreKitTest symbol triggers a dlopen that fails with dyld_fatal_error,
        // crashing the process before Swift's catch can run.
        // Guard here — before any StoreKitTest symbol is touched — so the lazy load
        // of StoreKitTest never occurs and the crash is prevented entirely.
        // For home-screen simulator testing on iOS 26+: launch from Xcode (scheme injects
        // the .storekit config automatically via -_XCStoreKitConfigurationFilePath).
        if #available(iOS 26, *) {
            print("[StoreKitDebug] iOS 26+ simulator — XCTest.framework absent from runtime.")
            print("[StoreKitDebug]   SKTestSession skipped to prevent dyld_fatal_error crash.")
            print("[StoreKitDebug]   Use Xcode Run (⌘R) to test the paywall; the scheme injects")
            print("[StoreKitDebug]   ReviewReplyProducts.storekit automatically.")
            return
        }

        // iOS 17/18 simulator: XCTest.framework is present — SKTestSession works.

        // If Xcode already injected a StoreKit config via the scheme launch argument,
        // both paths would be active simultaneously — no-op here.
        let xcodeAlreadyInjected = ProcessInfo.processInfo.arguments
            .contains("-_XCStoreKitConfigurationFilePath")
        guard !xcodeAlreadyInjected else {
            print("[StoreKitDebug] Xcode injected StoreKit config — SKTestSession not needed.")
            return
        }

        guard let url = Bundle.main.url(
            forResource: "ReviewReplyProducts", withExtension: "storekit"
        ) else {
            print("[StoreKitDebug] ERROR: ReviewReplyProducts.storekit not found in bundle.")
            print("[StoreKitDebug]   Bundle: \(Bundle.main.bundlePath)")
            return
        }

        guard let fileData = try? Data(contentsOf: url), !fileData.isEmpty else {
            print("[StoreKitDebug] ERROR: .storekit file unreadable/empty at \(url.path)")
            return
        }

        print("[StoreKitDebug] Found .storekit (\(fileData.count) bytes). Activating session…")

        do {
            let s = try SKTestSession(contentsOf: url)
            s.resetToDefaultState()
            s.disableDialogs = true   // suppress StoreKit system dialogs in simulator
            session = s               // retain — must outlive all Product.products() calls
            print("[StoreKitDebug] Test session activated (home-screen simulator launch).")
        } catch {
            let nsErr = error as NSError
            print("[StoreKitDebug] ERROR: SKTestSession(contentsOf:) threw")
            print("[StoreKitDebug]   domain : \(nsErr.domain)")
            print("[StoreKitDebug]   code   : \(nsErr.code)")
            print("[StoreKitDebug]   message: \(nsErr.localizedDescription)")
            if let under = nsErr.userInfo[NSUnderlyingErrorKey] as? NSError {
                print("[StoreKitDebug]   underlying → domain:\(under.domain) code:\(under.code)")
            }
        }
#else
        // Physical device — SKTestSession is not supported outside XCTest infrastructure.
        // StoreKit uses the real sandbox automatically on device debug builds.
        // To test: Settings → App Store → Sandbox Account (App Store Connect sandbox tester).
        print("[StoreKitDebug] Physical device — SKTestSession skipped. Using StoreKit sandbox.")
#endif
    }
}
#endif
