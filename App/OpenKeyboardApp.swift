import SwiftUI

@main
struct OpenKeyboardApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var dictation = DictationCoordinator.shared

    var body: some Scene {
        WindowGroup {
            ContentView()
                .onAppear {
                    dictation.setHostAppActive(scenePhase == .active)
                }
                .onChange(of: scenePhase) { _, newPhase in
                    dictation.setHostAppActive(newPhase == .active)
                }
                .onOpenURL { url in
                    dictation.handleDeepLink(url)
                }
                .sheet(isPresented: $dictation.isDeepLinkOverlayPresented) {
                    DictationOverlayView()
                        .presentationDetents([.height(210)])
                        .presentationDragIndicator(.visible)
                }
        }
    }
}
