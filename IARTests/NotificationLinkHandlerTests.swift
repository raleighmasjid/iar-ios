//
//  NotificationLinkHandlerTests.swift
//  IARTests
//
//  Created by Ameir Al-Zoubi on 12/8/26.
//

import Foundation
import Testing
import UIKit
@testable import IAR

struct NotificationLinkHandlerTests {

    @MainActor
    @Test func inAppMessageActionsRouteThroughAppDelegate() throws {
        let delegate = AppDelegate()
        let activity = NSUserActivity(activityType: NSUserActivityTypeBrowsingWeb)
        activity.webpageURL = URL(string: "https://raleighmasjid.org/events")
        let handled = delegate.application(.shared, continue: activity) { _ in }
        #expect(handled)
        #expect(delegate.linkRouter.presentedLink?.webLink.url == "https://raleighmasjid.org/events")

        let url = try #require(URL(string: "iarmasjid://raleighmasjid.org/news"))
        let opened = delegate.application(.shared, open: url)
        #expect(opened)
        #expect(delegate.linkRouter.presentedLink?.webLink.url == "https://raleighmasjid.org/news")
    }

    @Test func extractLinkUsesURLKeyAndTitleFromUserInfo() {
        let userInfo: [AnyHashable: Any] = [
            "url": "https://raleighmasjid.org/ramadan",
            "title": "Ramadan Schedule"
        ]

        let result = NotificationLinkHandler.extractLink(from: userInfo)
        #expect(result == WebLink(url: "https://raleighmasjid.org/ramadan", title: "Ramadan Schedule"))
    }

    @Test func extractLinkFallsBackToLinkKeyAndDefaultTitle() {
        let userInfo: [AnyHashable: Any] = [
            "link": "https://raleighmasjid.org/news/1"
        ]

        let result = NotificationLinkHandler.extractLink(from: userInfo)
        #expect(result == WebLink(url: "https://raleighmasjid.org/news/1", title: NotificationLinkHandler.defaultWebTitle))
    }

    @Test func extractLinkPrefersURLKeyOverLinkKey() {
        let userInfo: [AnyHashable: Any] = [
            "url": "https://raleighmasjid.org/primary",
            "link": "https://raleighmasjid.org/secondary"
        ]

        let result = NotificationLinkHandler.extractLink(from: userInfo)
        #expect(result?.url == "https://raleighmasjid.org/primary")
    }

    @Test func extractLinkUsesNotificationTitleWhenPayloadTitleMissing() {
        let userInfo: [AnyHashable: Any] = [
            "url": "https://raleighmasjid.org/event"
        ]

        let result = NotificationLinkHandler.extractLink(from: userInfo, notificationTitle: "Friday Khutbah")
        #expect(result?.title == "Friday Khutbah")
    }

    @Test func extractLinkSupportsFCMNotificationLinkAndApsAlertTitle() {
        let userInfo: [AnyHashable: Any] = [
            "gcm.notification.link": "https://raleighmasjid.org/announcement",
            "aps": [
                "alert": [
                    "title": "Special Announcement"
                ]
            ]
        ]

        let result = NotificationLinkHandler.extractLink(from: userInfo)
        #expect(result == WebLink(url: "https://raleighmasjid.org/announcement", title: "Special Announcement"))
    }

    @Test func extractLinkSupportsFcmOptionsLink() {
        let userInfo: [AnyHashable: Any] = [
            "fcm_options": [
                "link": "https://raleighmasjid.org/donate"
            ]
        ]

        let result = NotificationLinkHandler.extractLink(from: userInfo)
        #expect(result == WebLink(url: "https://raleighmasjid.org/donate", title: "IAR"))
    }

    @Test func resolveCustomSchemeWithURLQueryParam() {
        let result = NotificationLinkHandler.resolveURLString(
            "iarmasjid://open?url=https%3A%2F%2Fraleighmasjid.org%2Fdonate%3Fsource%3Dfcm&title=Donate%20Now"
        )

        #expect(result == WebLink(url: "https://raleighmasjid.org/donate?source=fcm", title: "Donate Now"))
    }

    @Test func resolveCustomSchemeWithLinkQueryParam() {
        let result = NotificationLinkHandler.resolveURLString(
            "iarmasjid://open?link=https%3A%2F%2Fraleighmasjid.org%2Fnews"
        )

        #expect(result == WebLink(url: "https://raleighmasjid.org/news", title: "IAR"))
    }

    @Test func resolveCustomSchemeHostRewritesToHTTPSAndStripsTitleParam() {
        let result = NotificationLinkHandler.resolveURLString(
            "iarmasjid://raleighmasjid.org/events/123?tab=details&title=Community%20Dinner#rsvp"
        )

        #expect(result == WebLink(url: "https://raleighmasjid.org/events/123?tab=details#rsvp", title: "Community Dinner"))
    }

    @Test func resolveRejectsUnsafeAndUnsupportedSchemes() {
        #expect(NotificationLinkHandler.resolveURLString("javascript:alert(1)") == nil)
        #expect(NotificationLinkHandler.resolveURLString("file:///etc/passwd") == nil)
        #expect(NotificationLinkHandler.resolveURLString("iarmasjid://open?url=javascript:alert(1)") == nil)
        #expect(NotificationLinkHandler.resolveURLString("https://") == nil)
        #expect(NotificationLinkHandler.resolveURLString("   ") == nil)
    }
}
