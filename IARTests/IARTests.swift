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

    @Test func keepsEarliestUniqueRequestsAndReservesOtherSlots() {
        let times = (1...80).reversed().map { day in
            PrayerTime(prayer: .fajr, adhan: now.addingTimeInterval(Double(day) * 86400), iqamah: nil)
        }
        for reserved in [0, 2, 63, 64, 65] {
            let result = PrayerNotification.upcoming(times + times, enabled: [.fajr],
                                                     now: now, reserved: reserved)
            #expect(result == Array(times.reversed().prefix(max(0, 63 - reserved))))
        }
    }

    @Test func filtersByReminderTimeAndEnabledPrayer() {
        let sunrise = PrayerTime(prayer: .shuruq, adhan: now.addingTimeInterval(1800), iqamah: nil)
        let fajr = PrayerTime(prayer: .fajr, adhan: now.addingTimeInterval(60), iqamah: nil)
        #expect(sunrise.notificationTime == now)
        #expect(PrayerNotification.upcoming([sunrise, fajr], enabled: [.shuruq],
                                            now: now, reserved: 0).isEmpty)
        #expect(PrayerNotification.upcoming([fajr, sunrise], enabled: [.fajr, .shuruq],
                                            now: now.addingTimeInterval(-1), reserved: 0) == [sunrise, fajr])
    }

    @Test func reminderFollowsLastAlert() throws {
        let times = (1...80).map { day in
            PrayerTime(prayer: .shuruq, adhan: now.addingTimeInterval(Double(day) * 86400), iqamah: nil)
        }
        for count in [1, 80] {
            let planned = PrayerNotification.upcoming(Array(times.prefix(count)), enabled: [.shuruq],
                                                      now: now, reserved: 0)
            let requests = PrayerNotification.requests(for: planned, notificationType: .silent)
            #expect(requests.count == min(count, 63) + 1)
            let reminder = try #require(requests.last)
            #expect(reminder.identifier == PrayerNotification.reminderIdentifier)
            #expect(reminder.content.sound == nil)
            let trigger = try #require(reminder.trigger as? UNCalendarNotificationTrigger)
            let last = try #require(planned.last)
            #expect(trigger.dateComponents.date == last.notificationTime.addingTimeInterval(900))
        }
        #expect(PrayerNotification.requests(for: [], notificationType: .silent).isEmpty)
    }

    @Test func recognizesExistingPrayerIdentifiers() {
        for prayer in Prayer.allCases {
            let time = PrayerTime(prayer: prayer, adhan: now, iqamah: nil)
            #expect(PrayerNotification.prayer(for: time.notificationIdentifier) == prayer)
        }
        #expect(PrayerNotification.prayer(for: "community-event") == nil)
    }

    @Test func ownsCurrentRequests() {
        let times = Prayer.allCases.map { PrayerTime(prayer: $0, adhan: now, iqamah: nil) }
        let requests = PrayerNotification.requests(for: times, notificationType: .silent)
        #expect(requests.count == times.count + 1)
        #expect(requests.allSatisfy(PrayerNotification.isOwned))
    }

    @Test func ownsLegacyPrayersButNotOtherUUIDRequests() {
        func request(title: String = "", body: String, id: String = UUID().uuidString) -> UNNotificationRequest {
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            let trigger = UNCalendarNotificationTrigger(dateMatching: DateComponents(hour: 5), repeats: false)
            return UNNotificationRequest(identifier: id, content: content, trigger: trigger)
        }
        let legacyBodies: [(String, Prayer)] = [("Fajr", .fajr), ("Shuruq is in 30 minutes", .shuruq), ("Dhuhr", .dhuhr),
                                                ("Asr", .asr), ("Maghrib", .maghrib), ("Isha", .isha)]
        for (body, prayer) in legacyBodies {
            #expect(PrayerNotification.prayer(for: request(body: body)) == prayer)
        }
        #expect(!PrayerNotification.isOwned(request(body: "Community dinner tonight")))
        #expect(!PrayerNotification.isOwned(request(title: "Reminder", body: "Fajr")))
        #expect(!PrayerNotification.isOwned(request(body: "Fajr", id: "community-event")))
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
