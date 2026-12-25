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
        BGTaskScheduler.shared.register(forTaskWithIdentifier: backgroundTaskIdentifier, using: nil) { bgTask in
            Task {
                await self.refreshNotifications()
                self.scheduleAppRefresh()
                bgTask.setTaskCompleted(success: true)
            }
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
    
    func refreshNotifications() async {
        let prayerProvider = NetworkPrayerProvider()
        guard let schedule = try? await prayerProvider.fetchPrayers(forceRefresh: false) else {
            return
        }
        
        let notificationSettings = NotificationSettings()
        let notificationController = NotificationController()
        let enabledPrayers = Prayer.allCases.filter { notificationSettings.isEnabled(for: $0) }
                
        await notificationController.scheduleNotifications(prayerDays: schedule.prayerDays,
                                                           enabledPrayers: enabledPrayers,
                                                           notificationType: notificationSettings.type)
        WidgetCenter.shared.reloadAllTimelines()
    }
}
