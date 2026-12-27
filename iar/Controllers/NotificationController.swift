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

        // Leave enabled prayers alone even if they aren't in the schedule, since it may be incomplete.
        let pending = await center.pendingNotificationRequests()
        let disabled = pending.map(\.identifier).filter { identifier in
            guard let prayer = PrayerNotification.prayer(for: identifier) else {
                return enabled.isEmpty && identifier == PrayerNotification.reminderIdentifier
            }
            return !enabled.contains(prayer)
        }
        center.removePendingNotificationRequests(withIdentifiers: disabled)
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

        let upcoming = PrayerNotification.upcoming(times: prayerDays.flatMap(\.prayerTimes), pending: pending,
                                                   enabled: enabled, now: Date())
        var failed = false
        for request in PrayerNotification.requests(for: upcoming, type: settings.type) {
            do {
                // Replaces any pending request with the same identifier.
                try await center.add(request)
            } catch {
                NSLog("Error scheduling notification: \(error)")
                failed = true
            }
        }
        if failed { return .failed }
        let allAreScheduled = enabled.allSatisfy { prayer in upcoming.contains { $0.prayer == prayer } }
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
