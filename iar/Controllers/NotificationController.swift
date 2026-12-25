//
//  NotificationController.swift
//  iar
//
//  Created by Ameir Al-Zoubi on 2/16/22.
//

import Foundation
import UserNotifications

@MainActor
final class NotificationController {
    static let shared = NotificationController()
    static let notificationLimit = 64
    static let reminderIdentifier = "prayer-schedule-refresh"
    private static let shuruqBody = "Shuruq is in 30 minutes"
    private let center = UNUserNotificationCenter.current()
    private var previous: Task<Result, Never>?

    enum Result {
        case success, denied, failed
        /// Nothing was scheduled because prayer times or permission aren't available yet, or the update was cancelled.
        case skipped
    }

    private init() {}

    func scheduleNotifications(prayerDays: [PrayerDay], requestPermission: Bool = false) async -> Result {
        // Serialize entire updates, including suspension points in notification center calls.
        let predecessor = previous
        let task = Task {
            _ = await predecessor?.value
            return await reconcile(prayerDays: prayerDays, requestPermission: requestPermission)
        }
        previous = task
        return await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
    }

    static func upcoming(_ times: [PrayerTime], enabled: [Prayer], now: Date, reserved: Int) -> [PrayerTime] {
        var seen = Set<String>()
        return Array(times.filter { enabled.contains($0.prayer) && $0.notificationTime > now }
            .sorted { $0.notificationTime < $1.notificationTime }
            .filter { seen.insert($0.notificationIdentifier).inserted }
            .prefix(max(0, notificationLimit - reserved - 1)))
    }

    static func prayer(for identifier: String) -> Prayer? {
        // Match existing date-based identifiers from earlier releases.
        let parts = identifier.split(separator: "-")
        guard parts.count == 4, parts.prefix(3).allSatisfy({ Int($0) != nil }) else { return nil }
        return Prayer.allCases.first { $0.title == parts[3] }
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

    static func isOwned(_ request: UNNotificationRequest) -> Bool {
        request.identifier == reminderIdentifier || prayer(for: request) != nil
    }

    private static func body(for prayer: Prayer) -> String {
        prayer == .shuruq ? shuruqBody : prayer.title
    }

    private func reconcile(prayerDays: [PrayerDay], requestPermission: Bool) async -> Result {
        guard !Task.isCancelled else { return .skipped }
        let settings = NotificationSettings()
        let enabled = Prayer.allCases.filter { settings.isEnabled(for: $0) }
        let pending = await center.pendingNotificationRequests()
        let owned = pending.filter(Self.isOwned)
        let times = Self.upcoming(prayerDays.flatMap(\.prayerTimes), enabled: enabled,
                                  now: Date(), reserved: pending.count - owned.count)
        let disabled = owned.filter { request in
            guard let prayer = Self.prayer(for: request) else { return enabled.isEmpty }
            return !enabled.contains(prayer)
        }
        center.removePendingNotificationRequests(withIdentifiers: disabled.map(\.identifier))
        guard !enabled.isEmpty else { return .success }

        let status = await center.notificationSettings().authorizationStatus
        if status == .notDetermined {
            guard requestPermission else { return .skipped }
            do {
                guard try await center.requestAuthorization(options: [.alert, .sound]) else { return .denied }
            } catch {
                return .failed
            }
        } else if status == .denied {
            return .denied
        }

        guard !times.isEmpty, !Task.isCancelled else { return .skipped }
        let requests = Self.requests(for: times, notificationType: settings.type)
        let desired = Set(requests.map(\.identifier))
        let existing = Dictionary(uniqueKeysWithValues: owned.map { ($0.identifier, $0) })
        // Don't stop for cancellation from here on, since removals without their replacements leave gaps.
        center.removePendingNotificationRequests(withIdentifiers: Array(Set(existing.keys).subtracting(desired)))

        for request in requests {
            if let old = existing[request.identifier], matches(old, request) { continue }
            do {
                try await center.add(request)
            } catch {
                NSLog("Error scheduling notification: \(error)")
            }
        }
        let actual = await center.pendingNotificationRequests()
        let verified = requests.allSatisfy { request in
            // A request whose time passed during this update has already been delivered.
            request.trigger?.nextPrayerDate == nil || actual.contains { matches($0, request) }
        }
        if !verified { NSLog("Prayer notification verification failed") }
        return verified ? .success : .failed
    }

    private func matches(_ old: UNNotificationRequest, _ new: UNNotificationRequest) -> Bool {
        old.identifier == new.identifier &&
        old.trigger?.nextPrayerDate == new.trigger?.nextPrayerDate &&
        old.content.body == new.content.body &&
        old.content.userInfo["adhanSound"] as? String == new.content.userInfo["adhanSound"] as? String &&
        old.content.userInfo["isSilent"] as? Bool == new.content.userInfo["isSilent"] as? Bool
    }

    static func requests(for times: [PrayerTime], notificationType: NotificationType) -> [UNNotificationRequest] {
        guard let last = times.last else { return [] }
        var requests = times.map { notificationRequest(prayerTime: $0, notificationType: notificationType) }
        let content = UNMutableNotificationContent()
        content.body = String(localized: "Open IAR to keep receiving prayer time notifications.")
        content.sound = notificationType == .silent ? nil : .default
        content.userInfo = ["isSilent": notificationType == .silent]
        let reminder = UNNotificationRequest(
            identifier: reminderIdentifier,
            content: content,
            trigger: trigger(at: last.notificationTime.addingTimeInterval(15 * 60))
        )
        requests.append(reminder)
        return requests
    }

    private static func trigger(at date: Date) -> UNCalendarNotificationTrigger {
        let components = Calendar.zonedCalendar.dateComponents(
            [.calendar, .timeZone, .year, .month, .day, .hour, .minute, .second], from: date
        )
        return UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
    }

    private static func notificationRequest(prayerTime: PrayerTime, notificationType: NotificationType) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.body = body(for: prayerTime.prayer)
        switch prayerTime.prayer {
        case .shuruq:
            content.sound = notificationType == .silent ? nil : UNNotificationSound.default
        default:
            content.sound = notificationType.notificationSound
        }
        
        content.userInfo = ["adhanSound": notificationType.rawValue]
        content.interruptionLevel = .timeSensitive
        return UNNotificationRequest(identifier: prayerTime.notificationIdentifier, content: content,
                                     trigger: trigger(at: prayerTime.notificationTime))
    }
}

private extension UNNotificationTrigger {
    var nextPrayerDate: Date? {
        (self as? UNCalendarNotificationTrigger)?.nextTriggerDate()
    }
}
