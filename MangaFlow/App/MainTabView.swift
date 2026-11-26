import SwiftUI

struct MainTabView: View {
    @Environment(AppContainer.self) private var container

    var body: some View {
        @Bindable var bindableContainer = container

        TabView(selection: $bindableContainer.selectedTab) {
            HomeView()
                .tabItem {
                    Label(MainTab.home.title, systemImage: MainTab.home.icon)
                }
                .tag(MainTab.home)

            DiscoverView()
                .tabItem {
                    Label(MainTab.discover.title, systemImage: MainTab.discover.icon)
                }
                .tag(MainTab.discover)

            LibraryView()
                .tabItem {
                    Label(MainTab.library.title, systemImage: MainTab.library.icon)
                }
                .tag(MainTab.library)

            StatisticsView()
                .tabItem {
                    Label(MainTab.statistics.title, systemImage: MainTab.statistics.icon)
                }
                .tag(MainTab.statistics)

            ProfileView()
                .tabItem {
                    Label(MainTab.profile.title, systemImage: MainTab.profile.icon)
                }
                .tag(MainTab.profile)
        }
        .tint(container.preferences.accentPalette.color)
        .preferredColorScheme(container.preferences.themePreference.colorScheme)
        .fullScreenCover(item: $bindableContainer.activeReaderContext) { readerContext in
            MangaReaderView(launchContext: readerContext)
                .environment(container)
        }
    }
}
