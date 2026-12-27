//
//  iarApp.swift
//  iar
//
//  Created by Ameir Al-Zoubi on 1/24/22.
//

import SwiftUI
import BackgroundTasks
import WidgetKit
import FirebaseCore
import FirebaseMessaging
import UserNotifications

@main
struct iarApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self)
    var appDelegate

    var body: some Scene {
        WindowGroup {
            MainView()
                .environmentObject(appDelegate.linkRouter)
        }
    }
}

class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate, MessagingDelegate {
    
    let backgroundTaskIdentifier = "com.lemosys.IARMasjid.localNotificationsRefresh"
    let linkRouter = NotificationLinkRouter()
    
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey : Any]? = nil
    ) -> Bool {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: backgroundTaskIdentifier, using: .main) { bgTask in
            // Schedule the next refresh first, so that it still happens if the app is terminated during this one.
            self.scheduleAppRefresh()
            self.handleAppRefresh(bgTask, provider: NetworkPrayerProvider(), notificationController: .shared)
        }

        scheduleAppRefresh()
        FirebaseApp.configure()
        
        // Set delegates
        UNUserNotificationCenter.current().delegate = self
        Messaging.messaging().delegate = self

        // Register for remote notifications on APNs
        application.registerForRemoteNotifications()
        
        return true
    }
    
    // Capture the APNs token and assign it to FCM
    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Messaging.messaging().apnsToken = deviceToken
    }
    
    // Receive the FCM registration token
    func messaging(_ messaging: Messaging, didReceiveRegistrationToken fcmToken: String?) {
        print("FCM registration token: \(String(describing: fcmToken))")
    }
    
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                  willPresent notification: UNNotification,
                                  withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
          completionHandler([[.banner, .sound, .badge]])
      }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else {
            completionHandler()
            return
        }
        let content = response.notification.request.content
        if let webLink = NotificationLinkHandler.extractLink(
            from: content.userInfo,
            notificationTitle: content.title
        ) {
            Task { @MainActor in
                self.linkRouter.open(webLink)
                completionHandler()
            }
        } else {
            completionHandler()
        }
    }

    // Firebase In-App Messaging calls these delegate methods directly for campaign actions.
    func application(_ app: UIApplication,
                     open url: URL,
                     options: [UIApplication.OpenURLOptionsKey : Any] = [:]) -> Bool {
        linkRouter.handle(url: url)
    }

    func application(_ application: UIApplication,
                     continue userActivity: NSUserActivity,
                     restorationHandler: @escaping ([UIUserActivityRestoring]?) -> Void) -> Bool {
        guard userActivity.activityType == NSUserActivityTypeBrowsingWeb,
              let url = userActivity.webpageURL else {
            return false
        }
        return linkRouter.handle(url: url)
    }
    
    func scheduleAppRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: backgroundTaskIdentifier)
        request.earliestBeginDate = Date().addingTimeInterval(60 * 60 * 24)
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            print("Error scheduling background task \(error)")
        }
    }
    
    @MainActor
    @discardableResult
    func handleAppRefresh(_ task: AppRefreshTask, provider: PrayerProvider,
                          notificationController: NotificationController) -> Task<Void, Never> {
        var isCompleted = false
        func complete(success: Bool) {
            guard !isCompleted else { return }
            isCompleted = true
            task.setTaskCompleted(success: success)
        }

        let refresh = Task {
            let success = await refreshNotifications(provider: provider, notificationController: notificationController)
            complete(success: success)
        }
        task.expirationHandler = {
            refresh.cancel()
            // Don't wait for the refresh to stop, since calls to the notification center can't be cancelled.
            Task { @MainActor in complete(success: false) }
        }
        return refresh
    }

    @MainActor
    private func refreshNotifications(provider: PrayerProvider, notificationController: NotificationController) async -> Bool {
        guard let schedule = try? await provider.fetchWithFallback(), !Task.isCancelled else { return false }
        let result = await notificationController.scheduleNotifications(prayerDays: schedule.prayerDays,
                                                                        settings: NotificationSettings())
        WidgetCenter.shared.reloadAllTimelines()
        return result == .success
    }
}

/// The parts of `BGTask` that a refresh uses, so tests can run one without the system.
protocol AppRefreshTask: AnyObject {
    var expirationHandler: (() -> Void)? { get set }
    func setTaskCompleted(success: Bool)
}

extension BGTask: AppRefreshTask {}
