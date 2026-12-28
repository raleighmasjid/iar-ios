//
//  ScheduleRefreshTests.swift
//  IARTests
//
//  Created by Ameir Al-Zoubi on 12/26/26.
//

import Foundation
import Testing
import UserNotifications
@testable import IAR

/// Runs the real provider, view model and notification controller with a fake network, notification
/// center and settings. The saved schedule covers only today, and it's between Fajr and Isha.
@MainActor
@Suite(.serialized)
final class ScheduleRefreshTests {
    private let suiteName = "ScheduleRefreshTests-\(UUID().uuidString)"
    private let store: UserDefaults
    private let settings: NotificationSettings
    private let center = FakeNotificationCenter()
    private let controller: NotificationController
    private let provider: NetworkPrayerProvider
    // Lazy because it responds to settings changes by sending requests, which could reach the next test.
    private lazy var viewModel = PrayerTimesViewModel(provider: provider, notificationSettings: settings,
                                                      notificationController: controller)

    private let throughTomorrow = PrayerSchedule.starting(hoursAgo: 6, days: 2)
    private lazy var todayOnly = PrayerSchedule(prayerDays: [throughTomorrow.prayerDays[0]], fridaySchedule: [])

    init() throws {
        FakeServer.requests = []
        store = try #require(UserDefaults(suiteName: suiteName))
        settings = NotificationSettings(store: store)
        controller = NotificationController(center: center)
        provider = NetworkPrayerProvider(session: FakeServer.session, cacheStore: store)
        saveFromApp(todayOnly)
    }

    deinit {
        UserDefaults.standard.removePersistentDomain(forName: suiteName)
    }

    private func saveFromApp(_ schedule: PrayerSchedule) {
        var cache = StoredDefault<PrayerSchedule?>(key: .prayerScheduleCache, defaultValue: nil, store: store)
        cache.wrappedValue = schedule
    }

    /// Waits for the request with this index, counting from 0.
    private func request(_ index: Int) async throws -> FakeServer {
        try await waitUntil { FakeServer.requests.count > index }
        return FakeServer.requests[index]
    }

    private func loadOffline() async throws {
        let load = viewModel.loadData()
        try await request(0).fail()
        await load.value
    }

    private func schedule(_ schedule: PrayerSchedule, requestPermission: Bool = false) async -> NotificationController.Result {
        await controller.scheduleNotifications(prayerDays: schedule.prayerDays, settings: settings,
                                               requestPermission: requestPermission)
    }

    // MARK: Background refresh

    @Test func expirationStopsAStalledRequest() async throws {
        let task = FakeRefreshTask()
        let refresh = AppDelegate().handleAppRefresh(task, provider: provider, notificationController: controller)
        let request = try await request(0)
        #expect(task.completions.isEmpty)

        task.expirationHandler?()
        try await waitUntil { request.isStopped }
        await refresh.value
        #expect(task.completions == [false])
    }

    @Test func expirationDoesNotWaitForNotifications() async throws {
        center.isBlocked = true
        let task = FakeRefreshTask()
        let refresh = AppDelegate().handleAppRefresh(task, provider: provider, notificationController: controller)
        try await request(0).respond(with: todayOnly)
        try await waitUntil { !center.waiting.isEmpty }
        #expect(task.completions.isEmpty)

        task.expirationHandler?()
        try await waitUntil { task.completions == [false] }

        center.unblock()
        await refresh.value
        #expect(task.completions == [false])
    }

    // MARK: Missing prayer times

    @Test func warnsWhenTheOnlyEnabledPrayerHasNoTimes() async throws {
        try await loadOffline()
        settings.setEnabled(true, for: .fajr)
        try await request(1).fail()
        try await waitUntil { viewModel.notificationAlert == .timesUnavailable }
        #expect(center.prayers.isEmpty)
    }

    @Test func warnsAndKeepsOtherPrayersThenRetrySchedules() async throws {
        try await loadOffline()
        settings.setEnabled(true, for: .isha)
        try await waitUntil { center.prayers == ["Isha"] }

        settings.setEnabled(true, for: .fajr)
        try await request(1).fail()
        try await waitUntil { viewModel.notificationAlert == .timesUnavailable }
        #expect(center.prayers == ["Isha"])

        viewModel.scheduleNotificationsForUser()
        try await request(2).respond(with: throughTomorrow)
        try await waitUntil { viewModel.notificationAlert == nil }
        #expect(center.prayers == ["Fajr", "Isha", "Isha"])
    }

    @Test func failedFetchDoesNotWarnIfAnotherLoadAddedTheTimes() async throws {
        settings.setEnabled(true, for: .fajr)
        let load = viewModel.loadData()
        let loadRequest = try await request(0)
        let update = viewModel.scheduleNotificationsForUser()
        let updateRequest = try await request(1)

        try loadRequest.respond(with: throughTomorrow)
        await load.value
        #expect(center.prayers == ["Fajr"])

        updateRequest.fail()
        await update.value
        #expect(viewModel.notificationAlert == nil)
    }

    // MARK: Pending notifications

    @Test func changesOnlyPrayerNotifications() async throws {
        let other = "community-breakfast-Fajr"
        try await center.add(UNNotificationRequest(identifier: other, content: UNNotificationContent(), trigger: nil))
        settings.setEnabled(true, for: .fajr)
        settings.setEnabled(true, for: .isha)
        #expect(await schedule(throughTomorrow) == .success)
        #expect(center.prayers == ["Fajr", "Isha", "Isha"])

        settings.setEnabled(false, for: .isha)
        settings.type = .silent
        #expect(await schedule(throughTomorrow) == .success)
        #expect(center.prayers == ["Fajr"])
        #expect(center.requests.values.allSatisfy { $0.content.sound == nil })

        settings.setEnabled(false, for: .fajr)
        #expect(await schedule(throughTomorrow) == .success)
        #expect(Array(center.requests.keys) == [other])
    }

    @Test func incompleteScheduleKeepsEnabledPrayers() async throws {
        settings.setEnabled(true, for: .fajr)
        settings.setEnabled(true, for: .isha)
        #expect(await schedule(throughTomorrow) == .success)
        #expect(center.prayers == ["Fajr", "Isha", "Isha"])
        #expect(center.requests.values.allSatisfy { $0.content.sound != nil })
        let dates = center.dates

        // The kept notifications and the reminder use the new sound, at the same times as before.
        settings.type = .silent
        #expect(await schedule(todayOnly) == .success)
        #expect(center.dates == dates)
        #expect(center.requests.values.allSatisfy { $0.content.sound == nil })

        // With Isha off, tomorrow's Fajr is the last one, so the reminder follows it.
        settings.setEnabled(false, for: .isha)
        #expect(await schedule(todayOnly) == .success)
        #expect(center.prayers == ["Fajr"])
        let fajr = try #require(center.dates.first { $0.key != PrayerNotification.reminderIdentifier })
        #expect(center.dates[PrayerNotification.reminderIdentifier] == fajr.value.addingTimeInterval(15 * 60))

        settings.setEnabled(false, for: .fajr)
        #expect(await schedule(todayOnly) == .success)
        #expect(center.requests.isEmpty)
    }

    @Test func removesANotificationWhoseCorrectedTimeHasPassed() async throws {
        settings.setEnabled(true, for: .asr)
        // Today's Asr is in 36 seconds, then corrected to 36 seconds ago.
        #expect(await schedule(.starting(hoursAgo: 5.99, days: 2)) == .success)
        #expect(center.prayers == ["Asr", "Asr"])

        #expect(await schedule(.starting(hoursAgo: 6.01, days: 2)) == .success)
        #expect(center.prayers == ["Asr"])
        let asr = try #require(center.dates.first { $0.key != PrayerNotification.reminderIdentifier })
        #expect(asr.value > Date().addingTimeInterval(23 * 3600))
        #expect(center.dates[PrayerNotification.reminderIdentifier] == asr.value.addingTimeInterval(15 * 60))
    }

    @Test func removesTheReminderWithTheLastScheduledPrayer() async {
        settings.setEnabled(true, for: .fajr)
        settings.setEnabled(true, for: .isha)
        #expect(await schedule(todayOnly) == .timesUnavailable)
        #expect(center.prayers == ["Isha"])

        settings.setEnabled(false, for: .isha)
        #expect(await schedule(todayOnly) == .timesUnavailable)
        #expect(center.requests.isEmpty)
    }

    @Test func reportsNotificationsThatCannotBeAdded() async {
        center.addError = CocoaError(.featureUnsupported)
        settings.setEnabled(true, for: .isha)
        #expect(await schedule(todayOnly) == .failed)
    }

    @Test func distinguishesPermissionDeniedFromAnError() async {
        settings.setEnabled(true, for: .isha)
        center.authorization = .notDetermined
        #expect(await schedule(todayOnly) == .permissionUndecided)

        center.permission = .success(false)
        #expect(await schedule(todayOnly, requestPermission: true) == .denied)

        center.permission = .failure(CocoaError(.featureUnsupported))
        #expect(await schedule(todayOnly, requestPermission: true) == .failed)
    }

    @Test func reportsAPrayerThatPassesDuringThePermissionPrompt() async {
        settings.setEnabled(true, for: .asr)
        center.authorization = .notDetermined
        center.permissionDelay = .seconds(1.5)
        // Asr is in one second.
        let schedule = PrayerSchedule.starting(hoursAgo: 6 - 1.0 / 3600, days: 1)
        #expect(await self.schedule(schedule, requestPermission: true) == .timesUnavailable)
    }

    // MARK: Out-of-order responses

    @Test func olderResponseDoesNotReplaceANewerSchedule() async throws {
        let load = viewModel.loadData()
        settings.setEnabled(true, for: .isha)
        let older = try await request(0)
        settings.setEnabled(true, for: .fajr)
        try await request(1).respond(with: throughTomorrow)
        try await waitUntil { center.prayers.count == 3 }

        try older.respond(with: todayOnly)
        await load.value
        #expect(FakeServer.requests.count == 2)
        expectTomorrowSurvived()
    }

    /// The app saves a newer schedule after the widget checks the cache, right before the widget saves its own.
    @Test func olderWidgetSaveDoesNotReplaceANewerAppSchedule() async throws {
        let widgetStore = try #require(InterruptedDefaults(suiteName: suiteName))
        let widget = NetworkPrayerProvider(isWidget: true, session: FakeServer.session, cacheStore: widgetStore)
        let widgetFetch = Task { try await widget.fetchPrayers(forceRefresh: true) }
        let request = try await request(0)

        var interruptions = 0
        widgetStore.beforeSaving = {
            interruptions += 1
            var newer = self.throughTomorrow
            newer.cacheDate = Date()
            self.saveFromApp(newer)
        }
        try request.respond(with: todayOnly)
        _ = try await widgetFetch.value
        #expect(interruptions == 1)

        settings.setEnabled(true, for: .fajr)
        settings.setEnabled(true, for: .isha)
        await viewModel.loadData().value
        #expect(FakeServer.requests.count == 1)
        expectTomorrowSurvived()
    }

    private func expectTomorrowSurvived() {
        #expect(viewModel.notificationAlert == nil)
        #expect(viewModel.prayerDays.count == 2)
        #expect(provider.cachedPrayerSchedule?.prayerDays.count == 2)
        #expect(center.prayers == ["Fajr", "Isha", "Isha"])
    }

    // MARK: Saved schedules

    @Test func fallsBackToAnOlderScheduleThatStillHasPrayers() async throws {
        var app = throughTomorrow
        app.cacheDate = Date().addingTimeInterval(-4 * 3600)
        saveFromApp(app)
        var widget = StoredDefault<PrayerSchedule?>(key: .widgetPrayerScheduleCache, defaultValue: nil, store: store)
        widget.wrappedValue = .starting(hoursAgo: 12, days: 1, cacheDate: Date().addingTimeInterval(-3 * 3600))

        let fetch = Task { try await provider.fetchWithFallback() }
        try await request(0).fail()
        #expect(try await fetch.value.prayerDays.count == 2)
    }
}

struct SavedScheduleTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func widgetRetriesOnlyAnOlderSchedule() {
        func retry(cacheAge: TimeInterval, hoursAgo: Double = 6) -> Date? {
            PrayerSchedule.starting(hoursAgo: hoursAgo, days: 1, cacheDate: now.addingTimeInterval(-cacheAge), now: now)
                .widgetRetryDate(now: now)
        }
        #expect(retry(cacheAge: 60) == nil)
        #expect(retry(cacheAge: 3600) == now.addingTimeInterval(3600))
        // The last prayer is in half an hour.
        #expect(retry(cacheAge: 3600, hoursAgo: 9.5) == now.addingTimeInterval(1800))
    }

    @Test func futureCacheDateIsNotValid() {
        #expect(PrayerSchedule.starting(hoursAgo: 6, days: 1, cacheDate: now, now: now).isValidCache(at: now))
        #expect(!PrayerSchedule.starting(hoursAgo: 6, days: 1, cacheDate: now.addingTimeInterval(60), now: now).isValidCache(at: now))
    }

    @Test func decodesDaysInOrder() throws {
        let schedule = PrayerSchedule.starting(hoursAgo: 6, days: 3)
        let reversed = PrayerSchedule(prayerDays: schedule.prayerDays.reversed(), fridaySchedule: [])
        let decoded = try JSONDecoder().decode(PrayerSchedule.self, from: JSONEncoder().encode(reversed))
        #expect(decoded.prayerDays == schedule.prayerDays)
    }
}

// MARK: - Helpers

private struct TimedOut: Error {}

@MainActor
private func waitUntil(_ condition: () -> Bool) async throws {
    let deadline = Date().addingTimeInterval(10)
    while !condition() {
        guard Date() < deadline else { throw TimedOut() }
        try await Task.sleep(for: .milliseconds(20))
    }
}

private extension PrayerSchedule {
    /// Each day's prayers are two hours apart. The first Fajr was `hoursAgo`.
    static func starting(hoursAgo: Double, days: Int, cacheDate: Date? = nil, now: Date = Date()) -> PrayerSchedule {
        let prayerDays = (0..<days).map { day in
            func time(_ index: Double) -> Date {
                now.addingTimeInterval((Double(day) * 24 - hoursAgo + index * 2) * 3600)
            }
            return PrayerDay(
                date: max(time(0), now),
                hijri: HijriComponents(monthName: "Rajab", day: 16, year: 1448, month: 7),
                adhan: AdhanSchedule(fajr: time(0), shuruq: time(1), dhuhr: time(2), asr: time(3), maghrib: time(4), isha: time(5)),
                iqamah: IqamahSchedule(fajr: time(0), dhuhr: time(2), asr: time(3), maghrib: time(4), isha: time(5), taraweeh: nil)
            )
        }
        return PrayerSchedule(prayerDays: prayerDays, fridaySchedule: [], cacheDate: cacheDate)
    }
}

/// Holds each request until the test responds to it.
private final class FakeServer: URLProtocol {
    @MainActor static var requests: [FakeServer] = []
    @MainActor private(set) var isStopped = false

    static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeServer.self]
        return URLSession(configuration: configuration)
    }()

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { DispatchQueue.main.async { Self.requests.append(self) } }
    override func stopLoading() { DispatchQueue.main.async { self.isStopped = true } }

    func respond(with schedule: PrayerSchedule) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let url = try #require(request.url)
        let response = try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try encoder.encode(schedule))
        client?.urlProtocolDidFinishLoading(self)
    }

    func fail() {
        client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
    }
}

/// Runs a closure right before each save.
private final class InterruptedDefaults: UserDefaults {
    var beforeSaving: (() -> Void)?

    override func set(_ value: Any?, forKey defaultName: String) {
        beforeSaving?()
        super.set(value, forKey: defaultName)
    }
}

private final class FakeRefreshTask: AppRefreshTask {
    var expirationHandler: (() -> Void)?
    var completions: [Bool] = []
    func setTaskCompleted(success: Bool) { completions.append(success) }
}

@MainActor
private final class FakeNotificationCenter: PendingNotificationCenter {
    private(set) var requests: [String: UNNotificationRequest] = [:]
    var addError: Error?
    var authorization = UNAuthorizationStatus.authorized
    /// The answer when the user is asked for permission.
    var permission: Result<Bool, Error> = .success(true)
    var permissionDelay = Duration.zero

    /// While blocked, asking for pending notifications doesn't return.
    var isBlocked = false
    private(set) var waiting: [CheckedContinuation<Void, Never>] = []

    func unblock() {
        isBlocked = false
        waiting.forEach { $0.resume() }
        waiting = []
    }

    /// The names of the scheduled prayers in alphabetical order.
    var prayers: [String] {
        let names = Set(Prayer.allCases.map(\.title))
        return requests.values.map(\.content.body).filter(names.contains).sorted()
    }

    /// When each request will be delivered, by identifier.
    var dates: [String: Date] {
        requests.compactMapValues { ($0.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() }
    }

    func authorizationStatus() async -> UNAuthorizationStatus { authorization }
    func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool {
        try await Task.sleep(for: permissionDelay)
        return try permission.get()
    }
    func pendingNotificationRequests() async -> [UNNotificationRequest] {
        if isBlocked { await withCheckedContinuation { waiting.append($0) } }
        return Array(requests.values)
    }
    func add(_ request: UNNotificationRequest) async throws {
        if let addError { throw addError }
        requests[request.identifier] = request
    }
    nonisolated func removePendingNotificationRequests(withIdentifiers identifiers: [String]) {
        MainActor.assumeIsolated { identifiers.forEach { requests[$0] = nil } }
    }
}
