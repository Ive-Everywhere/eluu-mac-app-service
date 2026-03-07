//
//  Eluu_AIApp.swift
//  Eluu AI
//
//  Created by Krishna Kaipa on 01/03/26.
//

import SwiftUI

@main
struct Eluu_AIApp: App {
    @State private var viewModel = AppViewModel()
    @State private var authManager = AuthManager()
    @State private var syncManager = SyncManager()

    var body: some Scene {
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
