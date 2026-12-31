import SwiftUI

/// Connects to the active printer and handles background transitions.
/// Belongs on the root view: tab contents are only created once their tab is opened.
struct ConnectionLifecycleModifier: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase
    let viewModel: DashboardViewModel
    /// The printer list fetches the other printers itself
    let isShowingPrinters: Bool

    func body(content: Content) -> some View {
        content
            .task {
                await viewModel.connectIfNeeded()
            }
            .task(id: scenePhase == .active && !isShowingPrinters) {
                if scenePhase == .active, !isShowingPrinters { await PrinterMonitor.poll() }
            }
            .onChange(of: scenePhase) { _, newPhase in
                viewModel.handleScenePhase(newPhase)
            }
    }
}
