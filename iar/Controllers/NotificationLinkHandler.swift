//
//  NotificationLinkHandler.swift
//  iar
//
//  Created by Ameir Al-Zoubi on 12/8/26.
//

import Foundation

struct PresentedWebLink: Identifiable, Equatable {
    let id = UUID()
    let webLink: WebLink
}

@MainActor
final class NotificationLinkRouter: ObservableObject {
    @Published var presentedLink: PresentedWebLink?

    func open(_ webLink: WebLink) {
        presentedLink = PresentedWebLink(webLink: webLink)
    }

    @discardableResult
    func handle(userInfo: [AnyHashable: Any], notificationTitle: String? = nil) -> Bool {
        guard let webLink = NotificationLinkHandler.extractLink(
            from: userInfo,
            notificationTitle: notificationTitle
        ) else {
            return false
        }
        open(webLink)
        return true
    }

    @discardableResult
    func handle(url: URL, fallbackTitle: String? = nil) -> Bool {
        guard let webLink = NotificationLinkHandler.resolveURL(url, fallbackTitle: fallbackTitle) else {
            return false
        }
        open(webLink)
        return true
    }
}

enum NotificationLinkHandler {
    static let urlKey = "url"
    static let linkKey = "link"
    static let titleKey = "title"
    static let gcmNotificationLinkKey = "gcm.notification.link"
    static let customScheme = "iarmasjid"
    static let defaultWebTitle = "IAR"

    static func extractLink(
        from userInfo: [AnyHashable: Any],
        notificationTitle: String? = nil
    ) -> WebLink? {
        let nestedData = userInfo["data"] as? [AnyHashable: Any]
        let fcmOptions = userInfo["fcm_options"] as? [AnyHashable: Any]
        let aps = userInfo["aps"] as? [AnyHashable: Any]
        let apsAlert = aps?["alert"] as? [AnyHashable: Any]

        let rawURL = nonEmptyString(userInfo[urlKey])
            ?? nonEmptyString(userInfo[linkKey])
            ?? nonEmptyString(userInfo[gcmNotificationLinkKey])
            ?? nonEmptyString(fcmOptions?[linkKey])
            ?? nonEmptyString(nestedData?[urlKey])
            ?? nonEmptyString(nestedData?[linkKey])

        guard let rawURL else {
            return nil
        }

        let explicitTitle = nonEmptyString(userInfo[titleKey])
            ?? nonEmptyString(nestedData?[titleKey])
            ?? nonEmptyString(apsAlert?[titleKey])
            ?? nonEmptyString(notificationTitle)

        return resolveURLString(rawURL, fallbackTitle: explicitTitle)
    }

    static func resolveURL(_ url: URL?, fallbackTitle: String? = nil) -> WebLink? {
        resolveURLString(url?.absoluteString, fallbackTitle: fallbackTitle)
    }

    static func resolveURLString(_ rawURI: String?, fallbackTitle: String? = nil) -> WebLink? {
        guard let trimmed = nonEmptyString(rawURI),
              let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased() else {
            return nil
        }

        switch scheme {
        case "http", "https":
            guard let host = components.host, !host.isEmpty else {
                return nil
            }
            return WebLink(
                url: trimmed,
                title: nonEmptyString(fallbackTitle) ?? defaultWebTitle
            )
        case customScheme:
            return resolveCustomSchemeComponents(components, fallbackTitle: fallbackTitle)
        default:
            return nil
        }
    }

    private static func resolveCustomSchemeComponents(
        _ components: URLComponents,
        fallbackTitle: String?
    ) -> WebLink? {
        let queryItems = components.queryItems ?? []
        let queryTitle = queryItems.first(where: { $0.name == titleKey }).flatMap { nonEmptyString($0.value) }
        let title = queryTitle ?? nonEmptyString(fallbackTitle) ?? defaultWebTitle

        let targetParam = queryItems.first(where: { $0.name == urlKey }).flatMap { nonEmptyString($0.value) }
            ?? queryItems.first(where: { $0.name == linkKey }).flatMap { nonEmptyString($0.value) }

        if let targetParam {
            guard let targetComponents = URLComponents(string: targetParam),
                  let targetScheme = targetComponents.scheme?.lowercased(),
                  targetScheme == "http" || targetScheme == "https",
                  let host = targetComponents.host, !host.isEmpty else {
                return nil
            }
            return WebLink(url: targetParam, title: title)
        }

        guard let host = components.host, !host.isEmpty, host.contains(".") else {
            return nil
        }

        var httpsComponents = URLComponents()
        httpsComponents.scheme = "https"
        httpsComponents.host = host
        httpsComponents.percentEncodedPath = components.percentEncodedPath

        let filteredQueryItems = queryItems.filter { $0.name != titleKey }
        if !filteredQueryItems.isEmpty {
            httpsComponents.queryItems = filteredQueryItems
        }
        httpsComponents.percentEncodedFragment = components.percentEncodedFragment

        guard let resolvedURL = httpsComponents.string else {
            return nil
        }

        return WebLink(url: resolvedURL, title: title)
    }

    private static func nonEmptyString(_ value: Any?) -> String? {
        guard let string = value as? String else {
            return nil
        }
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
