//
//  AmgiAppApp.swift
//  AmgiApp
//
//  Created by Vladimir Gusev on 27.03.2026.
//

import AppIntents
import SwiftUI
import RootFeature
#if targetEnvironment(macCatalyst)
import UIKit
#endif

/// The iOS app target holds only `@main` and the `AppShortcutsProvider`
/// (`Intents/AmgiShortcuts.swift`, which cannot live in a package target).
/// Dependency composition lives in `AmgiRoot.bootstrap()` and view composition
/// in `RootView`, both in the `RootFeature` package target — which is what lets
/// every other feature module drop from `public` to `package`.
@main
struct AnkiAppApp: App {
    init() {
        AmgiRoot.bootstrap()
        // Refreshes the deck list Siri offers for "Study <deck> in Amgi".
        AmgiShortcuts.updateAppShortcutParameters()
    }
    var body: some Scene {
        WindowGroup {
            RootView()
            #if targetEnvironment(macCatalyst)
                .onAppear { MacWindow.keepUsableSize() }
            #endif
        }
    }
}

#if targetEnvironment(macCatalyst)
/// On the Mac the window can be dragged to any size; below this the
/// review screen and sidebar get cramped.
@MainActor
private enum MacWindow {
    static func keepUsableSize() {
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            scene.sizeRestrictions?.minimumSize = CGSize(width: 800, height: 600)
        }
    }
}
#endif
