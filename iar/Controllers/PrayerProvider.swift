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
    func fetchPrayers(forceRefresh: Bool) async throws -> PrayerSchedule
}

class NetworkPrayerProvider: PrayerProvider {
    let session = URLSession.shared

    @StoredDefault(key: .prayerScheduleCache, defaultValue: nil)
    private(set) var cachedPrayerSchedule: PrayerSchedule?

    @MainActor
    func fetchPrayers(forceRefresh: Bool) async throws -> PrayerSchedule {
        if let cache = cachedPrayerSchedule, cache.isValidCache, cache.hasUpcomingPrayers, !forceRefresh {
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

extension PrayerSchedule {
    var hasUpcomingPrayers: Bool {
        let now = Date()
        return prayerDays.contains { $0.adhan.isha > now }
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
