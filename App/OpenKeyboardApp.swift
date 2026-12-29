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
                .alert(
                    linkTitle,
                    isPresented: Binding(
                        get: { quickActions.pendingLink != nil },
                        set: { if !$0 { quickActions.pendingLink = nil } }
                    ),
                    presenting: quickActions.pendingLink
                ) { link in
                    Button("Cancel", role: .cancel) {}
                    Button("Link") { quickActions.confirmPendingLink(link) }
                } message: { link in
                    Text(
                        (quickActions.isLinked(link.name) ? "This replaces the current link. " : "")
                            + "Ideas you send from the keyboard will go to \(link.host). Only continue if you made this link."
                    )
                }
        }
    }

    private var linkTitle: String {
        "Link \(quickActions.pendingLink?.name ?? "project")?"
    }
}
