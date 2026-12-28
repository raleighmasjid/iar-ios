//
//  NotificationController.swift
//  iar
//
//  Created by Ameir Al-Zoubi on 2/16/22.
//

import Foundation
import UserNotifications

/// Keeps the pending prayer notifications in line with the prayer schedule and the user's settings.
@MainActor
final class NotificationController {
    static let shared = NotificationController()

    enum Result {
        case success, denied, failed
        /// At least one enabled prayer has no upcoming notifications. Any other enabled prayers were scheduled.
        case timesUnavailable
        /// Nothing was scheduled because the user hasn't been asked for permission yet.
        case permissionUndecided
    }

    private let center: PendingNotificationCenter
    private var lastUpdate: Task<Result, Never>?

    init(center: PendingNotificationCenter = UNUserNotificationCenter.current()) {
        self.center = center
    }

    /// Updates run one at a time, in the order they were requested.
    func scheduleNotifications(prayerDays: [PrayerDay], settings: NotificationSettings,
                               requestPermission: Bool = false) async -> Result {
        let update = Task { [lastUpdate] in
            _ = await lastUpdate?.value
            return await self.update(prayerDays: prayerDays, settings: settings, requestPermission: requestPermission)
        }
        lastUpdate = update
        return await update.value
    }

    private func update(prayerDays: [PrayerDay], settings: NotificationSettings, requestPermission: Bool) async -> Result {
        let enabled = Prayer.allCases.filter { settings.isEnabled(for: $0) }

        let pending = await center.pendingNotificationRequests()
        let upcoming = PrayerNotification.upcoming(times: prayerDays.flatMap(\.prayerTimes), pending: pending,
                                                   enabled: enabled, now: Date())
        let requests = PrayerNotification.requests(for: upcoming, type: settings.type)

        // Remove the app's other prayer notifications, such as those for prayers that were turned off.
        let current = Set(requests.map(\.identifier))
        let outdated = pending.map(\.identifier).filter { identifier in
            let isOwned = identifier == PrayerNotification.reminderIdentifier || PrayerNotification.prayer(for: identifier) != nil
            return isOwned && !current.contains(identifier)
        }
        center.removePendingNotificationRequests(withIdentifiers: outdated)
        guard !enabled.isEmpty else { return .success }

        if !requestPermission, await center.authorizationStatus() == .notDetermined {
            return .permissionUndecided
        }
        do {
            // Only prompts the first time. After that, it returns the user's earlier choice.
            guard try await center.requestAuthorization(options: [.alert, .sound]) else { return .denied }
        } catch {
            return .failed
        }

        var failed = false
        for request in requests {
            do {
                // Replaces any pending request with the same identifier.
                try await center.add(request)
            } catch {
                NSLog("Error scheduling notification: \(error)")
                failed = true
            }
        }
        if failed { return .failed }
        // Check the time again, since a prayer can pass while the permission prompt is open.
        let now = Date()
        let allAreScheduled = enabled.allSatisfy { prayer in upcoming.contains { $0.prayer == prayer && $0.date > now } }
        return allAreScheduled ? .success : .timesUnavailable
    }
}

/// The parts of `UNUserNotificationCenter` that scheduling uses, so tests can run without the system.
protocol PendingNotificationCenter {
    func authorizationStatus() async -> UNAuthorizationStatus
    func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool
    func pendingNotificationRequests() async -> [UNNotificationRequest]
    func add(_ request: UNNotificationRequest) async throws
    func removePendingNotificationRequests(withIdentifiers identifiers: [String])
}

extension UNUserNotificationCenter: PendingNotificationCenter {
    func authorizationStatus() async -> UNAuthorizationStatus {
        await notificationSettings().authorizationStatus
    }
}
