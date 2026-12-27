//
//  PrayerNotification.swift
//  iar
//
//  Created by Ameir Al-Zoubi on 12/25/26.
//

import Foundation
import UserNotifications

/// Builds the app's prayer notification requests and recognizes them among all pending requests.
enum PrayerNotification {
    /// iOS allows 64 pending notifications per app. This leaves room for the reminder and any from Firebase.
    static let limit = 60
    static let reminderIdentifier = "prayer-schedule-refresh"

    /// The earliest enabled prayers, up to the limit.
    static func upcoming(_ times: [PrayerTime], enabled: [Prayer], now: Date) -> [PrayerTime] {
        Array(times.filter { enabled.contains($0.prayer) && $0.notificationTime > now }
            .sorted(comparingKeyPath: \.notificationTime)
            .prefix(limit))
    }

    /// A request for each prayer time, followed by a reminder to open the app once they run out.
    static func requests(for times: [PrayerTime], notificationType: NotificationType) -> [UNNotificationRequest] {
        guard let last = times.last else { return [] }
        let defaultSound: UNNotificationSound? = notificationType == .silent ? nil : .default

        let prayers = times.map { time in
            let isShuruq = time.prayer == .shuruq
            return request(identifier: time.notificationIdentifier,
                           body: isShuruq ? "Shuruq is in 30 minutes" : time.prayer.title,
                           sound: isShuruq ? defaultSound : notificationType.notificationSound,
                           interruptionLevel: .timeSensitive,
                           date: time.notificationTime)
        }
        let reminder = request(identifier: reminderIdentifier,
                               body: String(localized: "Open IAR to keep receiving prayer time notifications."),
                               sound: defaultSound,
                               interruptionLevel: .active,
                               date: last.notificationTime.addingTimeInterval(15 * 60))
        return prayers + [reminder]
    }

    /// The prayer that a request from this app is for. Reads the format of `PrayerTime.notificationIdentifier`.
    static func prayer(for identifier: String) -> Prayer? {
        let parts = identifier.split(separator: "-")
        guard parts.count == 4, parts.prefix(3).allSatisfy({ Int($0) != nil }) else { return nil }
        return Prayer.allCases.first { $0.title == parts[3] }
    }

    private static func request(identifier: String, body: String, sound: UNNotificationSound?,
                                interruptionLevel: UNNotificationInterruptionLevel, date: Date) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.body = body
        content.sound = sound
        content.interruptionLevel = interruptionLevel
        let components = Calendar.zonedCalendar.dateComponents(
            [.calendar, .timeZone, .year, .month, .day, .hour, .minute, .second], from: date
        )
        return UNNotificationRequest(identifier: identifier, content: content,
                                     trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false))
    }
}
