import SwiftUI

@main
struct OpenKeyboardApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var dictation = DictationCoordinator.shared
    @State private var quickActions = QuickActionCoordinator.shared

    var body: some Scene {
        WindowGroup {
            ContentView()
                .onAppear {
                    dictation.setHostAppActive(scenePhase == .active)
                }
                .onChange(of: scenePhase) { _, newPhase in
                    dictation.setHostAppActive(newPhase == .active)
                    switch newPhase {
                    case .active: quickActions.appDidBecomeActive()
                    case .background: quickActions.appDidEnterBackground()
                    default: break
                    }
                }
                .onOpenURL { url in
                    if !quickActions.handle(url) { dictation.handleDeepLink(url) }
                }
                .sheet(isPresented: $dictation.isDeepLinkOverlayPresented) {
                    DictationOverlayView()
                        .presentationDetents([.height(210)])
                        .presentationDragIndicator(.visible)
                }
                .sheet(item: $quickActions.run) { _ in
                    QuickActionRunView()
                }
        }
    }
}
