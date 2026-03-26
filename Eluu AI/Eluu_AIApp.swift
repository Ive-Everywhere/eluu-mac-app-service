//
//  Eluu_AIApp.swift
//  Eluu AI
//
//  Created by Krishna Kaipa on 01/03/26.
//

import SwiftUI
import Sparkle

@main
struct Eluu_AIApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var viewModel = AppViewModel()
    @State private var authManager = AuthManager()
    @State private var syncManager = SyncManager()
    @AppStorage("hasCompletedSetup") private var hasCompletedSetup = false

    // Sparkle auto-updater — checks for updates on launch and every 24h
    private let updaterController = SPUStandardUpdaterController(
        startingUpdater: true,
        updaterDelegate: nil,
        userDriverDelegate: nil
    )

    var body: some Scene {
        // Main window — opened on launch and reopen
        Window("Eluu", id: "main") {
            Group {
                if hasCompletedSetup {
                    MainWindowView(
                        viewModel: viewModel,
                        authManager: authManager,
                        syncManager: syncManager
                    )
                } else {
                    SetupView(
                        viewModel: viewModel,
                        authManager: authManager,
                        syncManager: syncManager,
                        onComplete: { hasCompletedSetup = true }
                    )
                }
            }
            .onAppear {
                if hasCompletedSetup {
                    if let _ = try? KeychainManager.shared.readEluuCredentials() {
                        syncManager.startSyncing(viewModel: viewModel)
                    }
                }
            }
        }
        .defaultSize(width: 480, height: 600)
        .windowResizability(.contentSize)

        // Menu bar icon — always present
        MenuBarExtra("Eluu Companion", systemImage: viewModel.menuBarIcon) {
            MenuBarView(
                viewModel: viewModel,
                authManager: authManager,
                syncManager: syncManager
            )
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        showMainWindow()
    }

    /// Called when user re-launches app (Spotlight, Finder, etc.) while already running
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            showMainWindow()
        }
        return true
    }

    private func showMainWindow() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            if let window = NSApplication.shared.windows.first(where: { $0.title == "Eluu" }) {
                window.makeKeyAndOrderFront(nil)
                NSApplication.shared.activate(ignoringOtherApps: true)
            }
        }
    }
}
