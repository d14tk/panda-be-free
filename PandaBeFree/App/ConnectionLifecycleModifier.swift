import SwiftUI

/// Connects to the active printer and handles background transitions.
/// Belongs on the root view: tab contents are only created once their tab is opened.
struct ConnectionLifecycleModifier: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase
    let viewModel: DashboardViewModel

    func body(content: Content) -> some View {
        content
            .task {
                await viewModel.connectIfNeeded()
            }
            .onChange(of: scenePhase) { _, newPhase in
                viewModel.handleScenePhase(newPhase)
            }
    }
}
