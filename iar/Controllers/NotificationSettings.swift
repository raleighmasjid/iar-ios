//
//  NotificationSettings.swift
//  iar
//
//  Created by Ameir Al-Zoubi on 2/5/22.
//

import Foundation
import Combine
import SwiftUI

class NotificationSettings: ObservableObject {
    
    enum Change {
        case prayerEnabled, prayerDisabled, typeChanged, permissionGranted
    }

    private let publisher = PassthroughSubject<Change, Never>()
    
    static let fajrKey = "fajrNotification"
    static let shuruqKey = "shuruqNotification"
    static let dhuhrKey = "dhuhrNotification"
    static let asrKey = "asrNotification"
    static let maghribKey = "maghribNotification"
    static let ishaKey = "ishaNotification"
    static let notificationTypeKey = "notificationType"
    
    @AppStorage private(set) var fajr: Bool
    @AppStorage private(set) var shuruq: Bool
    @AppStorage private(set) var dhuhr: Bool
    @AppStorage private(set) var asr: Bool
    @AppStorage private(set) var maghrib: Bool
    @AppStorage private(set) var isha: Bool
    @AppStorage var type: NotificationType {
        didSet {
            publisher.send(.typeChanged)
        }
    }

    init(store: UserDefaults = .standard) {
        _fajr = AppStorage(wrappedValue: false, Self.fajrKey, store: store)
        _shuruq = AppStorage(wrappedValue: false, Self.shuruqKey, store: store)
        _dhuhr = AppStorage(wrappedValue: false, Self.dhuhrKey, store: store)
        _asr = AppStorage(wrappedValue: false, Self.asrKey, store: store)
        _maghrib = AppStorage(wrappedValue: false, Self.maghribKey, store: store)
        _isha = AppStorage(wrappedValue: false, Self.ishaKey, store: store)
        _type = AppStorage(wrappedValue: .saadAlghamidi, Self.notificationTypeKey, store: store)
    }
    
    var didUpdate: AnyPublisher<Change, Never> {
        publisher.receive(on: RunLoop.main).eraseToAnyPublisher()
    }
    
    func isEnabled(for prayer: Prayer) -> Bool {
        switch prayer {
        case .fajr:
            return fajr
        case .shuruq:
            return shuruq
        case .dhuhr:
            return dhuhr
        case .asr:
            return asr
        case .maghrib:
            return maghrib
        case .isha:
            return isha
        }
    }
    
    func setEnabled(_ enabled: Bool, for prayer: Prayer) {
        switch prayer {
        case .fajr:
            fajr = enabled
        case .shuruq:
            shuruq = enabled
        case .dhuhr:
            dhuhr = enabled
        case .asr:
            asr = enabled
        case .maghrib:
            maghrib = enabled
        case .isha:
            isha = enabled
        }
        publisher.send(enabled ? .prayerEnabled : .prayerDisabled)
    }

    /// Call after notification permission is granted outside of scheduling, so enabled prayers get scheduled.
    func permissionGranted() {
        publisher.send(.permissionGranted)
    }
    
    func boundValue(for prayer: Prayer) -> Binding<Bool> {
        Binding(
            get: {
                self.isEnabled(for: prayer)
            },
            set: { newValue in
                self.setEnabled(newValue, for: prayer)
            }
        )
    }
}
