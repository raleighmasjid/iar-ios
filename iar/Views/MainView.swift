//
//  MainView.swift
//  iar
//
//  Created by Ameir Al-Zoubi on 2/1/22.
//

import SwiftUI
import Combine

struct MainView: View {
    
    @StateObject var prayerTimesViewModel = PrayerTimesViewModel(provider: NetworkPrayerProvider())
    @StateObject var newsViewModel = NewsViewModel(provider: NetworkNewsProvider())
    @StateObject var compassViewModel = CompassViewModel(provider: CoreLocationProvider())
    
    @EnvironmentObject var linkRouter: NotificationLinkRouter
    @Environment(\.scenePhase) var scenePhase
    @State var didEnterBackground = false

    let dayChange = NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)

    var body: some View {
        TabView {
            PrayerScreen(viewModel: prayerTimesViewModel)
            .tabItem {
                Label("Prayer", image: .tabPrayer)
            }
            
            QiblaScreen(viewModel: compassViewModel)
            .tabItem {
                Label("Qibla", image: .tabQibla)
            }
    
            NewsScreen(viewModel: newsViewModel)
            .tabItem {
                Label("News", image: .tabNews)
            }
            .badge(newsViewModel.badge ? "" : nil)
            
            DonateScreen()
            .tabItem {
                Label("Donate", image: .tabDonate)
            }
            
            MoreScreen()
            .tabItem {
                Label("Settings", image: .tabSettings)
            }
        }
        .tint(.accent)
        .environmentObject(prayerTimesViewModel.notificationSettings)
        .onAppear {
            styleTabBar()
            
            if prayerTimesViewModel.prayerDays.isEmpty {
                prayerTimesViewModel.loadData()
            }
            if newsViewModel.announcements == nil {
                newsViewModel.loadData()
            }
        }
        .onChange(of: scenePhase) { _, newPhase in
            switch newPhase {
            case .background:
                didEnterBackground = true
            case .active:
                if didEnterBackground {
                    didEnterBackground = false
                    prayerTimesViewModel.loadData()
                    newsViewModel.loadData()
                }
            default:
                break
            }
        }
        .onReceive(dayChange) { _ in
            prayerTimesViewModel.loadData()
            newsViewModel.loadData()
        }
        .onOpenURL { url in
            linkRouter.handle(url: url)
        }
        .sheet(item: $linkRouter.presentedLink) { presented in
            NavigationStack {
                WebView(presented.webLink)
                    .id(presented.id)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button {
                                linkRouter.presentedLink = nil
                            } label: {
                                Image(systemName: "xmark")
                            }
                            .accessibilityLabel("Close")
                        }
                    }
            }
            .tint(.accent)
        }
    }
    
    func styleTabBar() {
        let tabAppearance = UITabBarAppearance()
        tabAppearance.configureWithDefaultBackground()
        tabAppearance.stackedLayoutAppearance.normal.iconColor = UIColor(resource: .secondaryText)
        tabAppearance.stackedLayoutAppearance.normal.titleTextAttributes = [.foregroundColor: UIColor(resource: .secondaryText)]
        UITabBar.appearance().standardAppearance = tabAppearance
        UITabBar.appearance().scrollEdgeAppearance = tabAppearance
    }
}

#if DEBUG
#Preview {
    MainView()
        .environmentObject(NotificationLinkRouter())
}
#endif
