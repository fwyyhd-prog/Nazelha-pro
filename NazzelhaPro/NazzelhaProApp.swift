import SwiftUI

@main
struct NazzelhaProApp: App {
    @StateObject private var store = AppStore()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .tint(Theme.accentEnd)
        }
    }
}

struct ContentView: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        TabView(selection: $store.selectedTab) {
            HomeView()
                .tabItem { Label(store.tr("الرئيسية", "Home"), systemImage: "arrow.down.circle.fill") }
                .tag(0)
            DownloadsView()
                .tabItem { Label(store.tr("التحميلات", "Downloads"), systemImage: "arrow.down.to.line") }
                .badge(activeDownloadsCount)
                .tag(1)
            LibraryView()
                .tabItem { Label(store.tr("المكتبة", "Library"), systemImage: "folder.fill") }
                .tag(2)
            HistoryView()
                .tabItem { Label(store.tr("السجل", "History"), systemImage: "clock.arrow.circlepath") }
                .tag(3)
            SettingsView()
                .tabItem { Label(store.tr("الإعدادات", "Settings"), systemImage: "gearshape.fill") }
                .tag(4)
        }
        .preferredColorScheme(colorScheme)
        .environment(\.layoutDirection, store.settings.language == "en" ? .leftToRight : .rightToLeft)
        .alert(store.tr("تنبيه", "Notice"), isPresented: toastBinding) {
            Button(store.tr("حسنًا", "OK"), role: .cancel) { store.toastMessage = nil }
        } message: {
            Text(store.toastMessage ?? "")
        }
    }

    private var activeDownloadsCount: Int {
        store.items.filter { $0.status == .downloading || $0.status == .queued }.count
    }

    private var colorScheme: ColorScheme? {
        switch store.settings.theme {
        case "light": return .light
        case "system": return nil
        default: return .dark
        }
    }

    private var toastBinding: Binding<Bool> {
        Binding(
            get: { store.toastMessage != nil },
            set: { if !$0 { store.toastMessage = nil } }
        )
    }
}
