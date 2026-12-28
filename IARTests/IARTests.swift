//
//  IARTests.swift
//  IARTests
//
//  Created by Ameir Al-Zoubi on 3/14/25.
//

import Foundation
import Testing
import UserNotifications
@testable import IAR

struct IARTests {

    @Test func testNormalizedSmallestAngleAlreadyValid() {
        let angle1 = CompassAngle.valid(heading: 10, deviation: 0)
        #expect(angle1.normalizedSmallestAngle == 10)
        
        let angle2 = CompassAngle.valid(heading: -10, deviation: 0)
        #expect(angle2.normalizedSmallestAngle == -10)
    }
    
    @Test func testNormalizedSmallestAngleInvalid() {
        let angle1 = CompassAngle.invalid
        #expect(angle1.normalizedSmallestAngle == nil)
        
        let angle2 = CompassAngle.pending
        #expect(angle2.normalizedSmallestAngle == nil)
        
        let angle3 = CompassAngle.accessDenied
        #expect(angle3.normalizedSmallestAngle == nil)
    }
    
    @Test func testNormalizedSmallestAngleWindDown() {
        let angle1 = CompassAngle.valid(heading: 370, deviation: 0)
        #expect(angle1.normalizedSmallestAngle == 10)
        
        let angle2 = CompassAngle.valid(heading: 1070, deviation: 0)
        #expect(angle2.normalizedSmallestAngle == -10)
        
        let angle3 = CompassAngle.valid(heading: 540, deviation: 0)
        #expect(angle3.normalizedSmallestAngle == 180)
        
        let angle4 = CompassAngle.valid(heading: 541, deviation: 0)
        #expect(angle4.normalizedSmallestAngle == -179)
    }
    
    @Test func testNormalizedSmallestAngleWindUp() {
        let angle1 = CompassAngle.valid(heading: -370, deviation: 0)
        #expect(angle1.normalizedSmallestAngle == -10)
        
        let angle2 = CompassAngle.valid(heading: -1070, deviation: 0)
        #expect(angle2.normalizedSmallestAngle == 10)
        
        let angle3 = CompassAngle.valid(heading: -540, deviation: 0)
        #expect(angle3.normalizedSmallestAngle == 180)
        
        let angle4 = CompassAngle.valid(heading: -541, deviation: 0)
        #expect(angle4.normalizedSmallestAngle == 179)
    }

    @Test func adjustedEnd() {
        let adjusted1 = CompassAngle.adjustedEnd(from: 350, to: 10)
        #expect(adjusted1 == 370)
        
        let adjusted2 = CompassAngle.adjustedEnd(from: 10, to: 350)
        #expect(adjusted2 == -10)
        
        let adjusted3 = CompassAngle.adjustedEnd(from: 170, to: 190)
        #expect(adjusted3 == 190)
        
        let adjusted4 = CompassAngle.adjustedEnd(from: 180, to: 359)
        #expect(adjusted4 == 359)
        
        let adjusted5 = CompassAngle.adjustedEnd(from: 180, to: 1)
        #expect(adjusted5 == 1)
        
        let adjusted6 = CompassAngle.adjustedEnd(from: 400, to: 50)
        #expect(adjusted6 == 410)
    }
}

struct PrayerNotificationTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func times(_ prayer: Prayer, days: Int) -> [PrayerTime] {
        (1...days).map { PrayerTime(prayer: prayer, adhan: now.addingTimeInterval(Double($0) * 86400), iqamah: nil) }
    }

    @Test func keepsEarliestPrayersWithinTheLimit() {
        let times = times(.fajr, days: 80)
        let upcoming = PrayerNotification.upcoming(times: times.reversed(), pending: [], enabled: [.fajr], now: now)
        #expect(upcoming == times.prefix(60).map(PrayerNotification.init(time:)))
    }

    @Test func filtersByNotificationTimeAndEnabledPrayer() {
        let sunrise = PrayerTime(prayer: .shuruq, adhan: now.addingTimeInterval(1800), iqamah: nil)
        let fajr = PrayerTime(prayer: .fajr, adhan: now.addingTimeInterval(60), iqamah: nil)
        #expect(sunrise.notificationTime == now)
        #expect(PrayerNotification.upcoming(times: [sunrise, fajr], pending: [], enabled: [.shuruq], now: now).isEmpty)
        #expect(PrayerNotification.upcoming(times: [fajr, sunrise], pending: [], enabled: [.fajr, .shuruq],
                                            now: now.addingTimeInterval(-1)).map(\.prayer) == [.shuruq, .fajr])
    }

    @Test func reminderFollowsLastPrayer() throws {
        let times = times(.shuruq, days: 3)
        let requests = PrayerNotification.requests(for: times.map(PrayerNotification.init(time:)), type: .silent)
        #expect(requests.count == 4)
        let reminder = try #require(requests.last)
        #expect(reminder.identifier == PrayerNotification.reminderIdentifier)
        #expect(reminder.content.sound == nil)
        let trigger = try #require(reminder.trigger as? UNCalendarNotificationTrigger)
        #expect(trigger.dateComponents.date == times[2].notificationTime.addingTimeInterval(900))
        #expect(PrayerNotification.requests(for: [], type: .silent).isEmpty)
    }

    @Test func recognizesOnlyPrayerIdentifiers() {
        for prayer in Prayer.allCases {
            let time = PrayerTime(prayer: prayer, adhan: now, iqamah: nil)
            #expect(PrayerNotification.prayer(for: time.notificationIdentifier) == prayer)
        }
        for other in [UUID().uuidString, "community-breakfast-Fajr", "2026-new-year-Fajr", "2026-12-26-Breakfast"] {
            #expect(PrayerNotification.prayer(for: other) == nil)
        }
    }
}

struct PrayerScheduleTests {
    private func decode(fridaySchedule: String) throws -> PrayerSchedule {
        let json = """
        {
          "prayer_days": [{
            "date": "2026-12-25T00:00:00-05:00",
            "hijri": { "day": 16, "month": "Rajab", "month_numeric": 7, "year": 1448 },
            "adhan": {
              "fajr": "2026-12-25T06:07:00-05:00", "shuruq": "2026-12-25T07:23:00-05:00",
              "dhuhr": "2026-12-25T12:16:00-05:00", "asr": "2026-12-25T14:49:00-05:00",
              "maghrib": "2026-12-25T17:07:00-05:00", "isha": "2026-12-25T18:23:00-05:00"
            },
            "iqamah": {
              "fajr": "2026-12-25T06:30:00-05:00", "dhuhr": "2026-12-25T13:35:00-05:00",
              "asr": "2026-12-25T15:30:00-05:00", "maghrib": "2026-12-25T17:17:00-05:00",
              "isha": "2026-12-25T19:30:00-05:00", "taraweeh": null
            }
          }],
          "friday_schedule": [\(fridaySchedule)]
        }
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(PrayerSchedule.self, from: Data(json.utf8))
    }

    private func fridayPrayer(campus: String) -> String {
        """
        { "title": "Title", "shift_name": "1st Shift", "time": "11:30", "campus": "\(campus)",
          "speaker": "Speaker", "description": "Description", "image_url": "https://example.com/image.jpg" }
        """
    }

    @Test func skipsFridayPrayersAtUnknownCampuses() throws {
        let entries = ["atwater", "new-campus", "page"].map(fridayPrayer).joined(separator: ",")
        let schedule = try decode(fridaySchedule: entries)
        #expect(schedule.prayerDays.count == 1)
        #expect(schedule.fridaySchedule.map(\.campus) == [.atwater, .page])
    }

    @Test func rejectsMalformedFridayPrayers() {
        #expect(throws: DecodingError.self) {
            try decode(fridaySchedule: #"{ "campus": "atwater" }"#)
        }
    }

    @Test func roundTripsThroughTheCache() throws {
        var schedule = try decode(fridaySchedule: fridayPrayer(campus: "page"))
        schedule.cacheDate = Date(timeIntervalSince1970: 1_800_000_000)
        let cached = try JSONDecoder().decode(PrayerSchedule.self, from: JSONEncoder().encode(schedule))
        #expect(cached.prayerDays == schedule.prayerDays)
        #expect(cached.fridaySchedule == schedule.fridaySchedule)
        #expect(cached.cacheDate == schedule.cacheDate)
    }
}
