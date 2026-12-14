import SwiftUI

/// Tabs on iPhone, sidebar on iPad (and iPhone landscape on Max models).
struct MobileRootView: View {
    @Environment(MobileModel.self) private var model
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var tab: MobileSection = .overview

    var body: some View {
        @Bindable var model = model
        Group {
            if sizeClass == .regular {
                NavigationSplitView {
                    List(MobileSection.allCases, selection: $model.selection) { section in
                        Label(section.title, systemImage: section.symbolName).tag(section)
                    }
                    .navigationTitle("SpaceBridge")
                } detail: {
                    NavigationStack { screen(model.selection ?? .overview) }
                }
            } else {
                TabView(selection: $tab) {
                    ForEach([MobileSection.overview, .photos, .files, .device]) { section in
                        NavigationStack { screen(section) }
                            .tabItem { Label(section.title, systemImage: section.symbolName) }
                            .tag(section)
                    }
                    NavigationStack { MoreView() }
                        .tabItem { Label("More", systemImage: "ellipsis.circle") }
                        .tag(MobileSection.settings)
                }
            }
        }
        .alert("Something went wrong", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(model.errorMessage ?? "") }
    }

    @ViewBuilder
    private func screen(_ section: MobileSection) -> some View {
        switch section {
        case .overview: MobileOverviewView()
        case .photos: PhotosHubView()
        case .files: FilesView()
        case .device: DeviceView()
        case .tips: TipsView()
        case .privacy: MobilePrivacyView()
        case .settings: MobileSettingsView()
        case .support: MobileSupportView()
        }
    }
}

private struct MoreView: View {
    var body: some View {
        List {
            NavigationLink { TipsView() } label: { Label("Storage Tips", systemImage: "lightbulb") }
            NavigationLink { MobilePrivacyView() } label: { Label("Privacy", systemImage: "hand.raised") }
            NavigationLink { MobileSettingsView() } label: { Label("Settings", systemImage: "gearshape") }
            NavigationLink { MobileSupportView() } label: { Label("Support the Developer", systemImage: "heart").foregroundStyle(.pink) }
        }
        .navigationTitle("More")
    }
}
