//
//  ScheduleRefreshTests.swift
//  IARTests
//
//  Created by Ameir Al-Zoubi on 12/26/26.
//

import Foundation
import Testing
import UserNotifications
import WidgetKit
@testable import IAR

@MainActor
struct BackgroundRefreshTests {
    @Test(.timeLimit(.minutes(1))) func expirationStopsAStalledFetch() async throws {
        let provider = StalledProvider()
        let task = FakeRefreshTask()
        var scheduled = 0
        AppDelegate().handleAppRefresh(task, provider: provider,
                                       notificationController: NotificationController(center: FakeNotificationCenter())) {
            scheduled += 1
        }
        #expect(scheduled == 1)

        try await waitUntil { StalledProtocol.started }
        #expect(task.completions.isEmpty)

        let expired = Date()
        task.expirationHandler?()
        try await waitUntil { !task.completions.isEmpty }
        #expect(Date().timeIntervalSince(expired) < 5)
        try await waitUntil { StalledProtocol.stopped }

        try await Task.sleep(for: .milliseconds(200))
        #expect(task.completions == [false])
        #expect(scheduled == 1)
    }

    /// The refresh is stuck either behind another update or in its own call to the notification center.
    @Test(arguments: [true, false]) func expirationDoesNotWaitForNotifications(behindAnotherUpdate: Bool) async throws {
        let center = BlockedNotificationCenter()
        let controller = NotificationController(center: center)
        if behindAnotherUpdate {
            Task { await controller.scheduleNotifications(prayerDays: []) }
            try await waitUntil { center.waiting.count == 1 }
        }

        let schedule = PrayerSchedule(prayerDays: [.starting(at: Date())], fridaySchedule: [])
        let provider = StubProvider(cached: schedule)
        provider.fetched = schedule
        let task = FakeRefreshTask()
        AppDelegate().handleAppRefresh(task, provider: provider, notificationController: controller) {}
        try await waitUntil { center.waiting.count == 1 }
        try await Task.sleep(for: .milliseconds(200))
        #expect(task.completions.isEmpty)

        task.expirationHandler?()
        #expect(task.completions == [false])

        center.unblock()
        try await Task.sleep(for: .milliseconds(200))
        #expect(task.completions == [false])
    }

    @Test func reportsSuccessOnce() async throws {
        let schedule = PrayerSchedule(prayerDays: [.starting(at: Date())], fridaySchedule: [])
        let provider = StubProvider(cached: schedule)
        provider.fetched = schedule
        let task = FakeRefreshTask()
        let suiteName = "BackgroundRefreshTests-\(UUID().uuidString)"
        let store = try #require(UserDefaults(suiteName: suiteName))
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }
        AppDelegate().handleAppRefresh(
            task, provider: provider,
            notificationController: NotificationController(center: FakeNotificationCenter(), settingsStore: store)
        ) {}
        try await waitUntil { !task.completions.isEmpty }
        task.expirationHandler?()
        #expect(task.completions == [true])
    }
}

@MainActor
final class MissingPrayerTimesTests {
    private let center = FakeNotificationCenter()
    private let suiteName = "MissingPrayerTimesTests-\(UUID().uuidString)"
    private let store: UserDefaults
    private let settings: NotificationSettings
    private let today: PrayerDay
    private let tomorrow: PrayerDay

    init() throws {
        store = try #require(UserDefaults(suiteName: suiteName))
        settings = NotificationSettings(store: store)
        // Between Fajr and Isha.
        today = .starting(at: Date().addingTimeInterval(-6 * 3600))
        tomorrow = .starting(at: Date().addingTimeInterval(18 * 3600))
    }

    deinit {
        UserDefaults.standard.removePersistentDomain(forName: suiteName)
    }

    private func viewModel(provider: StubProvider) async throws -> PrayerTimesViewModel {
        let viewModel = PrayerTimesViewModel(
            provider: provider,
            notificationSettings: settings,
            notificationController: NotificationController(center: center, settingsStore: store)
        )
        viewModel.loadData()
        try await waitUntil { !viewModel.loading }
        return viewModel
    }

    @Test func warnsWhenTheOnlyEnabledPrayerHasNoTimes() async throws {
        let provider = StubProvider(cached: PrayerSchedule(prayerDays: [today], fridaySchedule: []))
        let viewModel = try await viewModel(provider: provider)

        settings.setEnabled(true, for: .fajr)
        try await waitUntil { viewModel.notificationTimesUnavailable }
        #expect(center.prayers.isEmpty)
        #expect(!viewModel.notificationsFailed)
    }

    @Test func warnsAndKeepsOtherPrayersThenRetrySchedules() async throws {
        let provider = StubProvider(cached: PrayerSchedule(prayerDays: [today], fridaySchedule: []))
        let viewModel = try await viewModel(provider: provider)

        settings.setEnabled(true, for: .isha)
        try await waitUntil { center.prayers == [.isha] }
        #expect(!viewModel.notificationTimesUnavailable)

        settings.setEnabled(true, for: .fajr)
        try await waitUntil { viewModel.notificationTimesUnavailable }
        #expect(center.prayers == [.isha])

        provider.fetched = PrayerSchedule(prayerDays: [today, tomorrow], fridaySchedule: [])
        viewModel.scheduleNotificationsForUser()
        try await waitUntil { !viewModel.notificationTimesUnavailable }
        #expect(center.prayers.filter { $0 == .fajr }.count == 1)
        #expect(center.prayers.filter { $0 == .isha }.count == 2)
    }

    @Test func fetchesMissingTimesWithoutWarning() async throws {
        let provider = StubProvider(cached: PrayerSchedule(prayerDays: [today], fridaySchedule: []))
        let viewModel = try await viewModel(provider: provider)
        provider.fetched = PrayerSchedule(prayerDays: [today, tomorrow], fridaySchedule: [])

        settings.setEnabled(true, for: .fajr)
        try await waitUntil { center.prayers == [.fajr] }
        try await Task.sleep(for: .milliseconds(200))
        #expect(!viewModel.notificationTimesUnavailable)
    }
}

/// Runs the real provider against responses that the test releases when it chooses.
@MainActor
@Suite(.serialized)
final class ResponseOrderTests {
    private let suiteName = "ResponseOrderTests-\(UUID().uuidString)"
    private let store: UserDefaults
    private let session: URLSession
    private let settings: NotificationSettings
    private let center = FakeNotificationCenter()
    private let controller: NotificationController
    private let older: PrayerSchedule
    private let newer: PrayerSchedule

    init() throws {
        store = try #require(UserDefaults(suiteName: suiteName))
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [HeldProtocol.self]
        session = URLSession(configuration: configuration)
        HeldProtocol.requests = []
        settings = NotificationSettings(store: store)
        controller = NotificationController(center: center, settingsStore: store)

        let today = PrayerDay.starting(at: Date().addingTimeInterval(-6 * 3600))
        let tomorrow = PrayerDay.starting(at: Date().addingTimeInterval(18 * 3600))
        older = PrayerSchedule(prayerDays: [today], fridaySchedule: [])
        newer = PrayerSchedule(prayerDays: [today, tomorrow], fridaySchedule: [])
    }

    deinit {
        UserDefaults.standard.removePersistentDomain(forName: suiteName)
    }

    private func saveFromApp(_ schedule: PrayerSchedule) {
        var cache = StoredDefault<PrayerSchedule?>(key: .prayerScheduleCache, defaultValue: nil, store: store)
        cache.wrappedValue = schedule
    }

    private func viewModel() -> PrayerTimesViewModel {
        PrayerTimesViewModel(provider: NetworkPrayerProvider(session: session, cacheStore: store),
                             notificationSettings: settings, notificationController: controller)
    }

    private func expectTomorrowSurvived(in viewModel: PrayerTimesViewModel) {
        #expect(viewModel.prayerDays.count == 2)
        #expect(NetworkPrayerProvider(cacheStore: store).cachedPrayerSchedule?.prayerDays.count == 2)
        #expect(center.prayers.filter { $0 == .fajr }.count == 1)
        #expect(center.prayers.filter { $0 == .isha }.count == 2)
    }

    @Test func olderResponseDoesNotReplaceANewerSchedule() async throws {
        saveFromApp(older)
        let viewModel = viewModel()
        settings.setEnabled(true, for: .isha)
        viewModel.loadData()
        try await waitUntil { HeldProtocol.requests.count == 1 }
        settings.setEnabled(true, for: .fajr)
        try await waitUntil { HeldProtocol.requests.count == 2 }

        try HeldProtocol.requests[1].respond(with: newer)
        try await waitUntil { center.prayers.count == 3 }
        try HeldProtocol.requests[0].respond(with: older)
        try await waitUntil { !viewModel.loading }
        try await Task.sleep(for: .milliseconds(200))

        expectTomorrowSurvived(in: viewModel)
    }

    /// The app saves a newer schedule after the widget checks the cache, right before the widget saves its own.
    @Test func olderWidgetSaveDoesNotReplaceANewerAppSchedule() async throws {
        let widgetStore = try #require(InterruptedDefaults(suiteName: suiteName))
        let widget = NetworkPrayerProvider(isWidget: true, session: session, cacheStore: widgetStore)
        let widgetFetch = Task { try await widget.fetchPrayers(forceRefresh: false) }
        try await waitUntil { HeldProtocol.requests.count == 1 }

        var interruptions = 0
        widgetStore.beforeSaving = {
            interruptions += 1
            var saved = self.newer
            saved.cacheDate = Date()
            self.saveFromApp(saved)
        }
        try HeldProtocol.requests[0].respond(with: older)
        _ = try await widgetFetch.value
        #expect(interruptions == 1)

        settings.setEnabled(true, for: .isha)
        settings.setEnabled(true, for: .fajr)
        _ = await controller.scheduleNotifications(prayerDays: newer.prayerDays)
        #expect(center.prayers.count == 3)

        let viewModel = viewModel()
        viewModel.loadData()
        try await waitUntil { !viewModel.loading }
        try await Task.sleep(for: .milliseconds(200))

        #expect(HeldProtocol.requests.count == 1)
        expectTomorrowSurvived(in: viewModel)
    }
}

struct WidgetTimelineTests {
    private func schedule(cacheAge: TimeInterval, days: Int) -> PrayerSchedule {
        let prayerDays = (0..<days).map { PrayerDay.starting(at: Date().addingTimeInterval(Double($0 * 24 - 6) * 3600)) }
        return PrayerSchedule(prayerDays: prayerDays, fridaySchedule: [], cacheDate: Date().addingTimeInterval(-cacheAge))
    }

    @Test func staleScheduleKeepsEntriesAndRetriesInAnHour() async throws {
        let now = Date()
        let provider = StubProvider(cached: schedule(cacheAge: 3600, days: 3))
        let stale = PrayerTimelineEntry.timeline(prayerSchedule: try await provider.fetchWithFallback(), now: now)
        #expect(stale.entries.count > 12)
        #expect(stale.policy == .after(now.addingTimeInterval(3600)))

        provider.fetched = schedule(cacheAge: 0, days: 3)
        let fresh = PrayerTimelineEntry.timeline(prayerSchedule: try await provider.fetchWithFallback())
        #expect(fresh.entries.count == stale.entries.count)
        #expect(fresh.policy == .atEnd)
    }

    @Test func staleScheduleRetriesByItsLastPrayer() throws {
        let day = PrayerDay.starting(at: Date().addingTimeInterval(-9.5 * 3600))
        let schedule = PrayerSchedule(prayerDays: [day], fridaySchedule: [], cacheDate: .distantPast)
        #expect(PrayerTimelineEntry.timeline(prayerSchedule: schedule).policy == .after(day.adhan.isha))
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

private extension PrayerDay {
    /// Prayers two hours apart, from Fajr at `fajr` to Isha ten hours later.
    static func starting(at fajr: Date) -> PrayerDay {
        func time(_ index: Double) -> Date { fajr.addingTimeInterval(index * 2 * 3600) }
        return PrayerDay(
            date: max(fajr, Date()),
            hijri: HijriComponents(monthName: "Rajab", day: 16, year: 1448, month: 7),
            adhan: AdhanSchedule(fajr: time(0), shuruq: time(1), dhuhr: time(2), asr: time(3), maghrib: time(4), isha: time(5)),
            iqamah: IqamahSchedule(fajr: time(0), dhuhr: time(2), asr: time(3), maghrib: time(4), isha: time(5), taraweeh: nil)
        )
    }
}

/// Fails to fetch until `fetched` is set.
private final class StubProvider: PrayerProvider {
    var cachedPrayerSchedule: PrayerSchedule?
    var fetched: PrayerSchedule?

    init(cached: PrayerSchedule) {
        cachedPrayerSchedule = cached
    }

    func fetchPrayers(forceRefresh: Bool) async throws -> PrayerSchedule {
        guard let fetched else { throw URLError(.notConnectedToInternet) }
        cachedPrayerSchedule = fetched
        return fetched
    }
}

private final class StalledProvider: PrayerProvider {
    let cachedPrayerSchedule: PrayerSchedule? = nil
    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StalledProtocol.self]
        return URLSession(configuration: configuration)
    }()

    func fetchPrayers(forceRefresh: Bool) async throws -> PrayerSchedule {
        _ = try await session.data(from: "https://example.com/")
        throw URLError(.badServerResponse)
    }
}

/// Never responds.
private final class StalledProtocol: URLProtocol {
    nonisolated(unsafe) static var started = false
    nonisolated(unsafe) static var stopped = false

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { Self.started = true }
    override func stopLoading() { Self.stopped = true }
}

/// Holds each request until the test responds to it.
private final class HeldProtocol: URLProtocol {
    @MainActor static var requests: [HeldProtocol] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        DispatchQueue.main.async { Self.requests.append(self) }
    }
    override func stopLoading() {}

    func respond(with schedule: PrayerSchedule) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let url = try #require(request.url)
        let response = try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try encoder.encode(schedule))
        client?.urlProtocolDidFinishLoading(self)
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
    private var requests: [String: UNNotificationRequest] = [:]

    var prayers: [Prayer] {
        requests.values.compactMap { PrayerNotification.prayer(for: $0) }
    }

    func authorizationStatus() async -> UNAuthorizationStatus { .authorized }
    func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool { true }
    func pendingNotificationRequests() async -> [UNNotificationRequest] { Array(requests.values) }
    func add(_ request: UNNotificationRequest) async throws { requests[request.identifier] = request }
    nonisolated func removePendingNotificationRequests(withIdentifiers identifiers: [String]) {
        MainActor.assumeIsolated { identifiers.forEach { requests[$0] = nil } }
    }
}

/// Never answers a request for pending notifications until it's unblocked.
@MainActor
private final class BlockedNotificationCenter: PendingNotificationCenter {
    private(set) var waiting: [CheckedContinuation<Void, Never>] = []
    private var isBlocked = true

    func unblock() {
        isBlocked = false
        waiting.forEach { $0.resume() }
        waiting = []
    }

    func pendingNotificationRequests() async -> [UNNotificationRequest] {
        if isBlocked { await withCheckedContinuation { waiting.append($0) } }
        return []
    }
    func authorizationStatus() async -> UNAuthorizationStatus { .authorized }
    func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool { true }
    func add(_ request: UNNotificationRequest) async throws {}
    nonisolated func removePendingNotificationRequests(withIdentifiers identifiers: [String]) {}
}
