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

@MainActor
struct PrayerNotificationTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func keepsEarliestUniqueRequestsAndReservesOtherSlots() {
        let times = (1...80).reversed().map { day in
            PrayerTime(prayer: .fajr, adhan: now.addingTimeInterval(Double(day) * 86400), iqamah: nil)
        }
        for reserved in [0, 2, 63, 64, 65] {
            let result = NotificationController.upcoming(times + times, enabled: [.fajr],
                                                         now: now, reserved: reserved)
            #expect(result == Array(times.reversed().prefix(max(0, 63 - reserved))))
        }
    }

    @Test func filtersByReminderTimeAndEnabledPrayer() {
        let sunrise = PrayerTime(prayer: .shuruq, adhan: now.addingTimeInterval(1800), iqamah: nil)
        let fajr = PrayerTime(prayer: .fajr, adhan: now.addingTimeInterval(60), iqamah: nil)
        #expect(sunrise.notificationTime == now)
        #expect(NotificationController.upcoming([sunrise, fajr], enabled: [.shuruq],
                                                now: now, reserved: 0).isEmpty)
        #expect(NotificationController.upcoming([fajr, sunrise], enabled: [.fajr, .shuruq],
                                                now: now.addingTimeInterval(-1), reserved: 0) == [sunrise, fajr])
    }

    @Test func reminderFollowsLastAlert() throws {
        let times = (1...80).map { day in
            PrayerTime(prayer: .shuruq, adhan: now.addingTimeInterval(Double(day) * 86400), iqamah: nil)
        }
        for count in [1, 80] {
            let planned = NotificationController.upcoming(Array(times.prefix(count)), enabled: [.shuruq],
                                                          now: now, reserved: 0)
            let requests = NotificationController.requests(for: planned, notificationType: .silent)
            #expect(requests.count == min(count, 63) + 1)
            let reminder = try #require(requests.last)
            #expect(reminder.identifier == NotificationController.reminderIdentifier)
            #expect(reminder.content.sound == nil)
            let trigger = try #require(reminder.trigger as? UNCalendarNotificationTrigger)
            let last = try #require(planned.last)
            #expect(trigger.dateComponents.date == last.notificationTime.addingTimeInterval(900))
        }
        #expect(NotificationController.requests(for: [], notificationType: .silent).isEmpty)
    }

    @Test func recognizesExistingPrayerIdentifiers() {
        for prayer in Prayer.allCases {
            let time = PrayerTime(prayer: prayer, adhan: now, iqamah: nil)
            #expect(NotificationController.prayer(for: time.notificationIdentifier) == prayer)
        }
        #expect(NotificationController.prayer(for: "community-event") == nil)
    }

    @Test func ownsCurrentRequests() {
        let times = Prayer.allCases.map { PrayerTime(prayer: $0, adhan: now, iqamah: nil) }
        let requests = NotificationController.requests(for: times, notificationType: .silent)
        #expect(requests.count == times.count + 1)
        #expect(requests.allSatisfy(NotificationController.isOwned))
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
            #expect(NotificationController.prayer(for: request(body: body)) == prayer)
        }
        #expect(!NotificationController.isOwned(request(body: "Community dinner tonight")))
        #expect(!NotificationController.isOwned(request(title: "Reminder", body: "Fajr")))
        #expect(!NotificationController.isOwned(request(body: "Fajr", id: "community-event")))
    }
}
