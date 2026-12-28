//
//  URLSession.swift
//  iar
//
//  Created by Ameir Al-Zoubi on 2/2/22.
//

import Foundation

extension URLSession {
    func data(from url: String) async throws -> (Data, URLResponse) {
        try await data(from: URL(string: url)!)
    }
}
