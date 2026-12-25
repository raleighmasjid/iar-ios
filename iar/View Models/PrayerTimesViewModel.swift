//
//  PrayerTimesViewModel.swift
//  iar
//
//  Created by Ameir Al-Zoubi on 1/24/22.
//

import Foundation
import UIKit
import SwiftUI
import Combine
import WidgetKit

@MainActor
class PrayerTimesViewModel: ObservableObject {
    @Published var upcoming: PrayerTime?
    @Published var fridaySchedule: [FridayPrayer] = []
    @Published var notificationsDenied = false
    @Published var notificationsFailed = false
    @Published var error = false
    @Published var loading = false
    @Published var prayerDays: [PrayerDay] = []

    let notificationSettings: NotificationSettings
    
    private weak var timer: Timer?

    private let provider: PrayerProvider
    private var sortedTimes: [PrayerTime] = []

    private var cancellables = Set<AnyCancellable>()

    init(provider: PrayerProvider) {
        self.provider = provider
        self.notificationSettings = NotificationSettings()

        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.updateNextPrayer()
            }
        }

        notificationSettings.didUpdate
            .sink { [weak self] change in
                // Only prompt or warn in response to the user switching a prayer on.
                self?.scheduleNotifications(userEnabled: change == .prayerEnabled)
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
                await self.updateNotifications(requestPermission: true, showAlerts: false)
            } catch {
                self.error = true
                self.loading = false
            }
        }
    }
    
    func retryNotifications() {
        scheduleNotifications(userEnabled: true)
    }

    private func scheduleNotifications(userEnabled: Bool) {
        Task {
            let backgroundTask = BackgroundTask()
            defer { backgroundTask.end() }
            await updateNotifications(requestPermission: userEnabled, showAlerts: userEnabled)
        }
    }

    private func setPrayerData(schedule: PrayerSchedule) {
        prayerDays = schedule.prayerDays
            .filter { Calendar.zonedCalendar.compare(Date(), to: $0.date, toGranularity: .day) != .orderedDescending }
        fridaySchedule = schedule.fridaySchedule
        sortedTimes = prayerDays.flatMap(\.prayerTimes).sorted { $0.adhan < $1.adhan }
        updateNextPrayer()
    }

    private func updateNextPrayer() {
        let now = Date()
        let newUpcoming = sortedTimes.first { $0.adhan > now }
        if newUpcoming != upcoming {
            upcoming = newUpcoming
        }
    }

    private func updateNotifications(requestPermission: Bool, showAlerts: Bool) async {
        let result = await NotificationController.shared.scheduleNotifications(
            prayerDays: prayerDays, requestPermission: requestPermission
        )
        if showAlerts {
            notificationsDenied = result == .denied
            notificationsFailed = result == .failed
        }
    }
}

@MainActor
final class BackgroundTask {
    private var identifier: UIBackgroundTaskIdentifier = .invalid

    init() {
        identifier = UIApplication.shared.beginBackgroundTask { [weak self] in
            self?.end()
        }
    }

    func end() {
        guard identifier != .invalid else { return }
        UIApplication.shared.endBackgroundTask(identifier)
        identifier = .invalid
    }
}
