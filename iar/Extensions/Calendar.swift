//
//  Calendar.swift
//  iar
//
//  Created by Ameir Al-Zoubi on 12/25/26.
//

import Foundation

extension Calendar {
    static let zonedCalendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        if let zone = TimeZone(identifier: "America/New_York") {
            cal.timeZone = zone
        }
        return cal
    }()
}
