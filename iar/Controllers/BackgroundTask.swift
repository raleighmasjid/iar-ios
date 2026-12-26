//
//  BackgroundTask.swift
//  iar
//
//  Created by Ameir Al-Zoubi on 12/25/26.
//

import UIKit

/// Asks for extra time to finish work if the app is backgrounded. Call `end()` when the work is done.
@MainActor
final class BackgroundTask {
    private var identifier: UIBackgroundTaskIdentifier = .invalid

    init() {
        identifier = UIApplication.shared.beginBackgroundTask { [weak self] in
            self?.end()
        }
    }

    func end() {
        guard identifier != .invalid else { return }
        UIApplication.shared.endBackgroundTask(identifier)
        identifier = .invalid
    }
}
