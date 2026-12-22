//
//  AppIconColor.swift
//  AppShared
//

import Foundation
#if canImport(UIKit)
import OSLog
import AppCore
import UIKit
#endif

/// Puts Amgi's usual blue icon back if an earlier version left it green.
///
/// The icon used to turn green once today was done. It no longer does, but
/// iOS remembers an app's chosen icon across updates, so one that was green
/// at the time has to be changed back, once.
///
/// iOS only lets an app change its icon while it's open, and says so in an
/// alert ("You have changed the icon for “Amgi”"). So the change waits until
/// the app is in front with nothing else open. The green icon stays in the
/// asset catalog (AppIconDone, named in project.yml) so that iOS still has
/// it to change from.
@MainActor
enum AppIconColor {
    private static var isChanging = false
    private static var attempt: Task<Void, Never>?

    /// Unit tests and previews have no icon to change.
    static var isTestOrPreview: Bool {
        let environment = ProcessInfo.processInfo.environment
        return environment["XCTestConfigurationFilePath"] != nil
            || environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"
    }

    /// Does nothing when the icon is already the usual one.
    static func restoreUsual() {
        guard !isTestOrPreview else { return }
        attempt?.cancel()
        attempt = Task {
            // A few tries, a second apart: a sheet may be closing, or the
            // app may only just have opened.
            for _ in 0..<10 {
                if Task.isCancelled { return }
                if await restored() { return }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    /// Whether the icon is the usual one, or can't be changed at all.
    private static func restored() async -> Bool {
        #if canImport(UIKit)
        let app = UIApplication.shared
        guard app.supportsAlternateIcons, app.alternateIconName != nil else { return true }
        guard !isChanging, app.applicationState == .active, !somethingIsOpen else { return false }
        isChanging = true
        defer { isChanging = false }
        do {
            try await app.setAlternateIconName(nil)
            return true
        } catch {
            Log.widget.error("Changing the app icon failed: \(error)")
            return false
        }
        #else
        return true
        #endif
    }

    #if canImport(UIKit)
    /// A sheet, alert or full-screen cover over the app's main screen.
    private static var somethingIsOpen: Bool {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .contains { $0.isKeyWindow && $0.rootViewController?.presentedViewController != nil }
    }
    #endif
}
