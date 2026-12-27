//
//  PrayerSchedule.swift
//  iar
//
//  Created by Ameir Al-Zoubi on 2/19/22.
//

import Foundation

struct PrayerSchedule: Codable {
    let prayerDays: [PrayerDay]
    let fridaySchedule: [FridayPrayer]
    var cacheDate: Date?
    
    enum CodingKeys: String, CodingKey {
        case prayerDays = "prayer_days"
        case fridaySchedule = "friday_schedule"
        case cacheDate = "cache_date"
    }
    
    func isValidCache(at now: Date = Date()) -> Bool {
        guard let cacheTimestamp = cacheDate else {
            return false
        }
        let cacheInterval = now.timeIntervalSince(cacheTimestamp)
        
        // 5 minute cache lifetime. A negative interval means the device's clock was changed.
        return (0..<5 * 60).contains(cacheInterval)
    }

    var hasUpcomingPrayers: Bool {
        let now = Date()
        return prayerDays.contains { $0.adhan.isha > now }
    }

    /// When the widget should try to fetch again, or nil if this schedule is recent. An older one means the
    /// last fetch failed. WidgetKit limits daily reloads, so retrying more than hourly could use them up.
    func widgetRetryDate(now: Date = Date()) -> Date? {
        guard !isValidCache(at: now), let lastPrayer = prayerDays.last?.adhan.isha else { return nil }
        return min(now.addingTimeInterval(60 * 60), lastPrayer)
    }
}

extension PrayerSchedule {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        prayerDays = try container.decode([PrayerDay].self, forKey: .prayerDays).sorted { $0.date < $1.date }
        fridaySchedule = try container.decode([FridayEntry].self, forKey: .fridaySchedule).compactMap(\.prayer)
        cacheDate = try container.decodeIfPresent(Date.self, forKey: .cacheDate)
    }

    /// Skips Friday prayers at campuses this version doesn't know about, so that adding a campus
    /// to the API doesn't stop the rest of the schedule from loading.
    private struct FridayEntry: Decodable {
        let prayer: FridayPrayer?

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: FridayPrayer.CodingKeys.self)
            let campus = try container.decode(String.self, forKey: .campus)
            prayer = Campus(rawValue: campus) == nil ? nil : try FridayPrayer(from: decoder)
        }
    }
}
