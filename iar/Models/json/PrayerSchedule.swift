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
    
    var isValidCache: Bool {
        guard let cacheTimestamp = cacheDate else {
            return false
        }
        let cacheInterval = Date().timeIntervalSince(cacheTimestamp)
        
        // 5 minute cache lifetime. A negative interval means the device's clock was changed.
        return (0..<5 * 60).contains(cacheInterval)
    }

    var hasUpcomingPrayers: Bool {
        let now = Date()
        return prayerDays.contains { $0.adhan.isha > now }
    }
}

extension PrayerSchedule {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        prayerDays = try container.decode([PrayerDay].self, forKey: .prayerDays)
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
