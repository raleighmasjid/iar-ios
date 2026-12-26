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
    private let center: PendingNotificationCenter
    private let settingsStore: UserDefaults
    private var previous: Task<Result, Never>?

    enum Result {
        case success, denied, failed
        /// At least one enabled prayer has no upcoming times. Any other enabled prayers were scheduled.
        case timesUnavailable
        /// Nothing was scheduled because permission hasn't been decided yet, or the update was cancelled.
        case skipped
    }

    init(center: PendingNotificationCenter = UNUserNotificationCenter.current(), settingsStore: UserDefaults = .standard) {
        self.center = center
        self.settingsStore = settingsStore
    }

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

    private func reconcile(prayerDays: [PrayerDay], requestPermission: Bool) async -> Result {
        guard !Task.isCancelled else { return .skipped }
        let settings = NotificationSettings(store: settingsStore)
        let enabled = Prayer.allCases.filter { settings.isEnabled(for: $0) }
        let pending = await center.pendingNotificationRequests()
        let owned = pending.filter(PrayerNotification.isOwned)
        let disabled = owned.filter { request in
            guard let prayer = PrayerNotification.prayer(for: request) else { return enabled.isEmpty }
            return !enabled.contains(prayer)
        }
        center.removePendingNotificationRequests(withIdentifiers: disabled.map(\.identifier))
        guard !enabled.isEmpty else { return .success }

        if let failure = await authorizationFailure(requestPermission: requestPermission) { return failure }

        let now = Date()
        let allTimes = prayerDays.flatMap(\.prayerTimes)
        let timesUnavailable = !enabled.allSatisfy { prayer in
            allTimes.contains { $0.prayer == prayer && $0.notificationTime > now }
        }
        let times = PrayerNotification.upcoming(allTimes, enabled: enabled, now: now,
                                                reserved: pending.count - owned.count)
        guard !Task.isCancelled else { return .skipped }
        guard !times.isEmpty else { return timesUnavailable ? .timesUnavailable : .failed }
        let requests = PrayerNotification.requests(for: times, notificationType: settings.type)
        let desired = Set(requests.map(\.identifier))
        let existing = Dictionary(uniqueKeysWithValues: owned.map { ($0.identifier, $0) })
        // Don't stop for cancellation from here on, since removals without their replacements leave gaps.
        center.removePendingNotificationRequests(withIdentifiers: Array(Set(existing.keys).subtracting(desired)))

        for request in requests {
            if let old = existing[request.identifier], PrayerNotification.matches(old, request) { continue }
            do {
                try await center.add(request)
            } catch {
                NSLog("Error scheduling notification: \(error)")
            }
        }
        let actual = await center.pendingNotificationRequests()
        let verified = requests.allSatisfy { request in
            // A request whose time passed during this update has already been delivered.
            request.trigger?.nextFireDate == nil || actual.contains { PrayerNotification.matches($0, request) }
        }
        guard verified else {
            NSLog("Prayer notification verification failed")
            return .failed
        }
        return timesUnavailable ? .timesUnavailable : .success
    }

    /// Returns nil when notifications are allowed, or the result to report when they aren't.
    private func authorizationFailure(requestPermission: Bool) async -> Result? {
        switch await center.authorizationStatus() {
        case .denied:
            return .denied
        case .notDetermined:
            guard requestPermission else { return .skipped }
            do {
                return try await center.requestAuthorization(options: [.alert, .sound]) ? nil : .denied
            } catch {
                return .failed
            }
        default:
            return nil
        }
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
