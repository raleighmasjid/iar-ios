//
//  PrayerProvider.swift
//  iar
//
//  Created by Ameir Al-Zoubi on 2/1/22.
//

import Foundation
import Combine

protocol PrayerProvider: AnyObject {
    var cachedPrayerSchedule: PrayerSchedule? { get }
    /// Returns the cached schedule if it's recent, otherwise fetches it. `forceRefresh` always fetches.
    /// Throws if the fetch fails. Use `fetchWithFallback()` to fall back to an older cache.
    func fetchPrayers(forceRefresh: Bool) async throws -> PrayerSchedule
}

class NetworkPrayerProvider: PrayerProvider {
    private let session: URLSession

    // The app and widget are separate processes, so each saves only to its own cache and reads both.
    // If they shared one, either could overwrite a newer schedule that the other had just saved.
    @StoredDefault private var appSchedule: PrayerSchedule?
    @StoredDefault private var widgetSchedule: PrayerSchedule?
    private let isWidget: Bool

    init(isWidget: Bool = false, session: URLSession = .shared, cacheStore: UserDefaults = .appGroup) {
        self.isWidget = isWidget
        self.session = session
        _appSchedule = StoredDefault(key: .prayerScheduleCache, defaultValue: nil, store: cacheStore)
        _widgetSchedule = StoredDefault(key: .widgetPrayerScheduleCache, defaultValue: nil, store: cacheStore)
    }

    /// The most recent schedule saved by the app or the widget.
    var cachedPrayerSchedule: PrayerSchedule? {
        let now = Date()
        func savedDate(_ schedule: PrayerSchedule) -> Date {
            // A date in the future means the clock was changed, so prefer any other schedule.
            guard let date = schedule.cacheDate, date <= now else { return .distantPast }
            return date
        }
        return [appSchedule, widgetSchedule].compactMap { $0 }.max { savedDate($0) < savedDate($1) }
    }

    @MainActor
    func fetchPrayers(forceRefresh: Bool) async throws -> PrayerSchedule {
        if !forceRefresh, let cache = cachedPrayerSchedule, cache.isValidCache, cache.hasUpcomingPrayers {
            return cache
        }

        let started = Date()
        let (data, response) = try await session.data(from: "https://raleighmasjid.org/API/app/prayer-schedule/")
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var schedule = try decoder.decode(PrayerSchedule.self, from: data)
        guard schedule.hasUpcomingPrayers else { throw URLError(.cannotParseResponse) }
        // Requests can finish out of order. If one that started later has already been saved, use its
        // schedule instead of this older one.
        if let cache = cachedPrayerSchedule, let cacheDate = cache.cacheDate, cacheDate > started, cacheDate <= Date() {
            return cache
        }
        schedule.cacheDate = started
        if isWidget {
            widgetSchedule = schedule
        } else {
            appSchedule = schedule
        }
        return schedule
    }
}

extension PrayerProvider {
    @MainActor
    func fetchWithFallback() async throws -> PrayerSchedule {
        do {
            return try await fetchPrayers(forceRefresh: false)
        } catch {
            guard !Task.isCancelled, let cache = cachedPrayerSchedule, cache.hasUpcomingPrayers else {
                throw error
            }
            return cache
        }
    }
}
