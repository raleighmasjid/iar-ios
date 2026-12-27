//
//  PrayerNotification.swift
//  iar
//
//  Created by Ameir Al-Zoubi on 12/25/26.
//

import Foundation
import UserNotifications

/// A notification for one prayer time. Builds the app's requests and recognizes them among all pending requests.
struct PrayerNotification: Equatable {
    /// iOS allows 64 pending notifications per app. This leaves room for the reminder and any from Firebase.
    static let limit = 60
    static let reminderIdentifier = "prayer-schedule-refresh"

    let identifier: String
    let prayer: Prayer
    let date: Date

    /// The earliest notifications for enabled prayers, up to the limit. The schedule may be incomplete,
    /// so this includes pending notifications for times that aren't in it.
    static func upcoming(times: [PrayerTime], pending: [UNNotificationRequest], enabled: [Prayer],
                         now: Date) -> [PrayerNotification] {
        let scheduled = times.map(PrayerNotification.init(time:))
        let identifiers = Set(scheduled.map(\.identifier))
        let kept = pending.compactMap(PrayerNotification.init(request:)).filter { !identifiers.contains($0.identifier) }
        return Array((scheduled + kept)
            .filter { enabled.contains($0.prayer) && $0.date > now }
            .sorted(comparingKeyPath: \.date)
            .prefix(limit))
    }

    /// A request for each notification, followed by a reminder to open the app once they run out.
    static func requests(for notifications: [PrayerNotification], type: NotificationType) -> [UNNotificationRequest] {
        guard let last = notifications.last else { return [] }
        let defaultSound: UNNotificationSound? = type == .silent ? nil : .default

        let prayers = notifications.map { notification in
            let isShuruq = notification.prayer == .shuruq
            return request(identifier: notification.identifier,
                           body: isShuruq ? "Shuruq is in 30 minutes" : notification.prayer.title,
                           sound: isShuruq ? defaultSound : type.notificationSound,
                           interruptionLevel: .timeSensitive,
                           date: notification.date)
        }
        let reminder = request(identifier: reminderIdentifier,
                               body: String(localized: "Open IAR to keep receiving prayer time notifications."),
                               sound: defaultSound,
                               interruptionLevel: .active,
                               date: last.date.addingTimeInterval(15 * 60))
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

extension PrayerNotification {
    init(time: PrayerTime) {
        self.init(identifier: time.notificationIdentifier, prayer: time.prayer, date: time.notificationTime)
    }

    /// Reads back a pending request, or returns `nil` if it isn't for a prayer.
    init?(request: UNNotificationRequest) {
        guard let prayer = Self.prayer(for: request.identifier),
              let date = (request.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() else { return nil }
        self.init(identifier: request.identifier, prayer: prayer, date: date)
    }
}
