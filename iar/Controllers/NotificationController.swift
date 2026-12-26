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

    private func reconcile(prayerDays: [PrayerDay], requestPermission: Bool) async -> Result {
        guard !Task.isCancelled else { return .skipped }
        let settings = NotificationSettings()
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

        let times = PrayerNotification.upcoming(prayerDays.flatMap(\.prayerTimes), enabled: enabled,
                                                now: Date(), reserved: pending.count - owned.count)
        guard !times.isEmpty, !Task.isCancelled else { return .skipped }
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
        if !verified { NSLog("Prayer notification verification failed") }
        return verified ? .success : .failed
    }

    /// Returns nil when notifications are allowed, or the result to report when they aren't.
    private func authorizationFailure(requestPermission: Bool) async -> Result? {
        switch await center.notificationSettings().authorizationStatus {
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
