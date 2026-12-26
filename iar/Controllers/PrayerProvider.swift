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
    let session = URLSession.shared

    @StoredDefault(key: .prayerScheduleCache, defaultValue: nil)
    private(set) var cachedPrayerSchedule: PrayerSchedule?

    @MainActor
    func fetchPrayers(forceRefresh: Bool) async throws -> PrayerSchedule {
        if !forceRefresh, let cache = cachedPrayerSchedule, cache.isValidCache, cache.hasUpcomingPrayers {
            return cache
        }

        let (data, response) = try await session.data(from: "https://raleighmasjid.org/API/app/prayer-schedule/")
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var schedule = try decoder.decode(PrayerSchedule.self, from: data)
        guard schedule.hasUpcomingPrayers else { throw URLError(.cannotParseResponse) }
        schedule.cacheDate = Date()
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
