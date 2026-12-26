//
//  PrayerTimesViewModel.swift
//  iar
//
//  Created by Ameir Al-Zoubi on 1/24/22.
//

import Foundation
import SwiftUI
import Combine
import WidgetKit

@MainActor
class PrayerTimesViewModel: ObservableObject {
    @Published var upcoming: PrayerTime?
    @Published var fridaySchedule: [FridayPrayer] = []
    @Published var notificationsDenied = false
    @Published var notificationsFailed = false
    @Published var notificationTimesUnavailable = false
    @Published var error = false
    @Published var loading = false
    @Published var prayerDays: [PrayerDay] = []

    let notificationSettings: NotificationSettings
    
    private weak var timer: Timer?

    private let provider: PrayerProvider
    private let notificationController: NotificationController
    private var sortedTimes: [PrayerTime] = []

    private var cancellables = Set<AnyCancellable>()

    init(provider: PrayerProvider,
         notificationSettings: NotificationSettings = NotificationSettings(),
         notificationController: NotificationController? = nil) {
        self.provider = provider
        self.notificationSettings = notificationSettings
        self.notificationController = notificationController ?? .shared

        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.updateNextPrayer()
            }
        }

        notificationSettings.didUpdate
            .sink { [weak self] change in
                // Only prompt or warn in response to the user switching a prayer on.
                if change == .prayerEnabled {
                    self?.scheduleNotificationsForUser()
                } else {
                    self?.scheduleNotifications()
                }
            }.store(in: &cancellables)
    }
    
    deinit {
        timer?.invalidate()
    }
    
    func prayerDay(offset: Int = 0) -> PrayerDay? {
        return prayerDays[safe: offset]
    }
    
    func loadData() {
        loading = true
        if let cache = provider.cachedPrayerSchedule {
            setPrayerData(schedule: cache)
        }
        Task {
            do {
                let backgroundTask = BackgroundTask()
                defer { backgroundTask.end() }
                let schedule = try await self.provider.fetchWithFallback()
                self.setPrayerData(schedule: schedule)
                self.loading = false
                WidgetCenter.shared.reloadAllTimelines()
                // Prompts when prayers are already enabled but permission was never decided,
                // such as after restoring a backup to a new device.
                _ = await self.updateNotifications(requestPermission: true)
            } catch {
                self.error = true
                self.loading = false
            }
        }
    }
    
    /// Schedules notifications, asking for permission if needed and showing an alert if something goes wrong.
    func scheduleNotificationsForUser() {
        Task {
            let backgroundTask = BackgroundTask()
            defer { backgroundTask.end() }
            var result = await updateNotifications(requestPermission: true)
            if result == .timesUnavailable {
                // The loaded schedule may just be out of date, so get a new one before showing an alert.
                if let schedule = try? await provider.fetchPrayers(forceRefresh: true) {
                    setPrayerData(schedule: schedule)
                    WidgetCenter.shared.reloadAllTimelines()
                }
                result = await updateNotifications(requestPermission: true)
            }
            notificationsDenied = result == .denied
            notificationsFailed = result == .failed
            notificationTimesUnavailable = result == .timesUnavailable
        }
    }

    private func scheduleNotifications() {
        Task {
            let backgroundTask = BackgroundTask()
            defer { backgroundTask.end() }
            _ = await updateNotifications(requestPermission: false)
        }
    }

    private func setPrayerData(schedule: PrayerSchedule) {
        prayerDays = schedule.prayerDays
            .filter { Calendar.zonedCalendar.compare(Date(), to: $0.date, toGranularity: .day) != .orderedDescending }
        fridaySchedule = schedule.fridaySchedule
        sortedTimes = prayerDays.flatMap(\.prayerTimes).sorted(comparingKeyPath: \.adhan)
        updateNextPrayer()
    }

    private func updateNextPrayer() {
        let now = Date()
        let newUpcoming = sortedTimes.first { $0.adhan > now }
        if newUpcoming != upcoming {
            upcoming = newUpcoming
        }
    }

    private func updateNotifications(requestPermission: Bool) async -> NotificationController.Result {
        await notificationController.scheduleNotifications(prayerDays: prayerDays, requestPermission: requestPermission)
    }
}
