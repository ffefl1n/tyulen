import Foundation
import SwiftUI

@MainActor struct RootView: View {
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var downloads: DownloadManager

    var body: some View {
        TabView(selection: $app.selectedTab) {
            HomeView()
                .tabItem {
                    Label("Скачать", systemImage: "arrow.down.circle")
                }
                .tag(AppState.Tab.home)

            DownloadsView()
                .tabItem {
                    Label("Загрузки", systemImage: "tray.and.arrow.down")
                }
                .badge(downloads.activeCount)
                .tag(AppState.Tab.downloads)

            SettingsView()
                .tabItem {
                    Label("Настройки", systemImage: "gearshape")
                }
                .tag(AppState.Tab.settings)
        }
        .tint(Color.accentColor)
        .overlay(alignment: .bottom) {
            toastOverlay
        }
        .onOpenURL { url in
            app.handleIncoming(url)
        }
    }

    @ViewBuilder
    private var toastOverlay: some View {
        if let toast = app.toast {
            Text(toast.text)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Color.black.opacity(0.82), in: Capsule())
                .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
                .padding(.horizontal, 24)
                .padding(.bottom, 64)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .id(toast.id)
                .allowsHitTesting(false)
        }
    }
}
