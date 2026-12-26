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

    @StoredDefault private(set) var cachedPrayerSchedule: PrayerSchedule?

    init(session: URLSession = .shared, cacheStore: UserDefaults = .appGroup) {
        self.session = session
        _cachedPrayerSchedule = StoredDefault(key: .prayerScheduleCache, defaultValue: nil, store: cacheStore)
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
        // Requests can finish out of order, here or in the widget. If one that started later has already
        // been saved, use its schedule instead of replacing it with this older one.
        if let cache = cachedPrayerSchedule, let cacheDate = cache.cacheDate, cacheDate > started, cacheDate <= Date() {
            return cache
        }
        schedule.cacheDate = started
        cachedPrayerSchedule = schedule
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
