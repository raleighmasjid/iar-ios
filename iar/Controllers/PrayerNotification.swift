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
    static let pendingLimit = 64
    static let reminderIdentifier = "prayer-schedule-refresh"
    private static let soundKey = "adhanSound"

    /// The earliest enabled prayers that fit in the pending limit, leaving room for the reminder
    /// and for `reserved` requests that belong to other sources.
    static func upcoming(_ times: [PrayerTime], enabled: [Prayer], now: Date, reserved: Int) -> [PrayerTime] {
        var seen = Set<String>()
        return Array(times.filter { enabled.contains($0.prayer) && $0.notificationTime > now }
            .sorted(comparingKeyPath: \.notificationTime)
            .filter { seen.insert($0.notificationIdentifier).inserted }
            .prefix(max(0, pendingLimit - reserved - 1)))
    }

    /// A request for each prayer time, followed by a reminder to open the app once they run out.
    static func requests(for times: [PrayerTime], notificationType: NotificationType) -> [UNNotificationRequest] {
        guard let last = times.last else { return [] }
        let reminder = UNNotificationRequest(
            identifier: reminderIdentifier,
            content: content(body: String(localized: "Open IAR to keep receiving prayer time notifications."),
                             notificationType: notificationType),
            trigger: trigger(at: last.notificationTime.addingTimeInterval(15 * 60))
        )
        return times.map { request(for: $0, notificationType: notificationType) } + [reminder]
    }

    static func isOwned(_ request: UNNotificationRequest) -> Bool {
        request.identifier == reminderIdentifier || prayer(for: request) != nil
    }

    static func prayer(for request: UNNotificationRequest) -> Prayer? {
        if let prayer = prayer(for: request.identifier) { return prayer }
        // Releases before date-based identifiers scheduled prayers under random UUIDs. Other sources,
        // such as Firebase, can also use UUIDs, so only claim requests with a prayer notification's content.
        guard UUID(uuidString: request.identifier) != nil,
              request.trigger is UNCalendarNotificationTrigger,
              request.content.title.isEmpty else { return nil }
        return Prayer.allCases.first { body(for: $0) == request.content.body }
    }

    /// Parses `PrayerTime.notificationIdentifier`, whose format is shared with requests from earlier releases.
    static func prayer(for identifier: String) -> Prayer? {
        let parts = identifier.split(separator: "-")
        guard parts.count == 4, parts.prefix(3).allSatisfy({ Int($0) != nil }) else { return nil }
        return Prayer.allCases.first { $0.title == parts[3] }
    }

    static func matches(_ old: UNNotificationRequest, _ new: UNNotificationRequest) -> Bool {
        old.identifier == new.identifier &&
        old.trigger?.nextFireDate == new.trigger?.nextFireDate &&
        old.content.body == new.content.body &&
        old.content.userInfo[soundKey] as? String == new.content.userInfo[soundKey] as? String
    }

    private static func request(for prayerTime: PrayerTime, notificationType: NotificationType) -> UNNotificationRequest {
        let content = content(body: body(for: prayerTime.prayer), notificationType: notificationType)
        if prayerTime.prayer != .shuruq {
            content.sound = notificationType.notificationSound
        }
        content.interruptionLevel = .timeSensitive
        return UNNotificationRequest(identifier: prayerTime.notificationIdentifier, content: content,
                                     trigger: trigger(at: prayerTime.notificationTime))
    }

    private static func body(for prayer: Prayer) -> String {
        prayer == .shuruq ? "Shuruq is in 30 minutes" : prayer.title
    }

    private static func content(body: String, notificationType: NotificationType) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.body = body
        content.sound = notificationType == .silent ? nil : .default
        content.userInfo = [soundKey: notificationType.rawValue]
        return content
    }

    private static func trigger(at date: Date) -> UNCalendarNotificationTrigger {
        let components = Calendar.zonedCalendar.dateComponents(
            [.calendar, .timeZone, .year, .month, .day, .hour, .minute, .second], from: date
        )
        return UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
    }
}

extension UNNotificationTrigger {
    /// Nil once a calendar trigger's time has passed.
    var nextFireDate: Date? {
        (self as? UNCalendarNotificationTrigger)?.nextTriggerDate()
    }
}
