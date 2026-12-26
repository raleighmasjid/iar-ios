//
//  StoredDefault.swift
//  iar
//
//  Created by Ameir Al-Zoubi on 2/10/22.
//

import Foundation

@propertyWrapper
struct StoredDefault<T: Codable> {
    
    enum DefaultKey: String {
        case prayerScheduleCache
        case widgetPrayerScheduleCache
        case newsCache
        case viewedAnnouncements
    }
    
    let key: DefaultKey
    let defaultValue: T
    let store: UserDefaults

    init(key: DefaultKey, defaultValue: T, store: UserDefaults = .appGroup) {
        self.key = key
        self.defaultValue = defaultValue
        self.store = store
    }

    var wrappedValue: T {
        get {
            guard let data = store.object(forKey: key.rawValue) as? Data else {
                return defaultValue
            }

            let value = try? JSONDecoder().decode(T.self, from: data)
            return value ?? defaultValue
        }
        
        set {
            let data = try? JSONEncoder().encode(newValue)
            store.set(data, forKey: key.rawValue)
        }
    }
}

extension UserDefaults {
    /// Shared by the app and the widget.
    static let appGroup = UserDefaults(suiteName: "group.com.lemosys.IARMasjid")!
}
