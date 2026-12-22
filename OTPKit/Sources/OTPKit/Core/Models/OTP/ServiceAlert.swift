/*
 * Copyright (C) Open Transit Software Foundation
 *
 * Licensed under the Apache License, Version 2.0 (the "License");
 * you may not use this file except in compliance with the License.
 * You may obtain a copy of the License at
 *
 *      http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for the specific language governing permissions and
 * limitations under the License.
 */

import Foundation

/// A service alert on a leg of a trip: a detour, a closed stop, a changed
/// timetable. OTP attaches the alerts in effect while the leg runs.
///
/// Text arrives as plain text: some agencies send HTML, which is reduced to
/// plain text when the alert is read from the server.
public struct ServiceAlert: Codable, Hashable, Sendable {
    /// How serious the agency says the alert is. Only OTP 2.x GraphQL sends it.
    public enum Severity: String, Codable, Hashable, Sendable {
        case info = "INFO"
        case warning = "WARNING"
        case severe = "SEVERE"
        case unknown = "UNKNOWN_SEVERITY"
    }

    /// The server's identifier for the alert. OTP 2.x GraphQL sends one; REST does not.
    public let id: String?

    /// A one-line summary.
    public let header: String?

    /// The full text, with its line breaks.
    public let details: String?

    /// A web page about the alert. Only http and https links are kept.
    public let url: URL?

    /// Nil when the server does not say, as on every REST server.
    public let severity: Severity?

    /// An alert from text the host already has. A `url` that is not http or https
    /// is dropped, as it is for an alert read from a server.
    public init(id: String? = nil, header: String?, details: String?, url: URL? = nil, severity: Severity? = nil) {
        self.id = id
        self.header = header
        self.details = details
        self.url = url.flatMap(Self.webURL)
        self.severity = severity
    }

    /// An alert from the raw values a server sends: HTML becomes plain text, empty
    /// text becomes nil, a link that is not http or https is dropped, and a severity
    /// OTP adds later reads as unknown.
    init(wireID: String?, headerText: String?, descriptionText: String?, urlString: String?, severityLevel: String?) {
        self.init(
            id: wireID,
            header: Self.plainText(headerText),
            details: Self.plainText(descriptionText),
            url: urlString.flatMap { URL(string: $0.trimmingCharacters(in: .whitespacesAndNewlines)) },
            severity: severityLevel.map { Severity(rawValue: $0) ?? .unknown }
        )
    }

    /// The line that names the alert: its header, else the first line of its details.
    public var title: String {
        if let header { return header }
        if let firstLine = details?.split(separator: "\n").first { return String(firstLine) }
        return OTPLoc("service_alerts.badge", comment: "Label for a service alert on a trip, such as a detour or a closed stop")
    }

    /// False for an alert with no text at all, which has nothing to show.
    var hasText: Bool {
        header != nil || details != nil
    }

    // MARK: - Lists of alerts

    /// The alerts with repeats removed, in first-seen order. Alerts with ids match on
    /// the id; REST alerts have none, so those match on their text and link.
    public static func deduplicated(_ alerts: [ServiceAlert]) -> [ServiceAlert] {
        var seen = Set<String>()
        return alerts.filter { seen.insert($0.identity).inserted }
    }

    /// A leg's alerts as read from a server: without the empty ones, each once.
    static func cleaned(_ alerts: [ServiceAlert]) -> [ServiceAlert] {
        deduplicated(alerts.filter(\.hasText))
    }

    /// The alerts with the most serious first: severe, then warning, unknown or no
    /// severity, then info. Alerts of the same rank keep their order. A leg's row
    /// names only its first alert beside the worst alert's mark, so a minor alert
    /// must never come first while a severe one waits behind it.
    static func mostSeriousFirst(_ alerts: [ServiceAlert]) -> [ServiceAlert] {
        alerts.enumerated()
            .sorted { ($0.element.seriousRank, $0.offset) < ($1.element.seriousRank, $1.offset) }
            .map(\.element)
    }

    /// 0 for severe, 1 for warning, unknown or none, 2 for info.
    private var seriousRank: Int {
        switch severity {
        case .severe: 0
        case .warning, .unknown, nil: 1
        case .info: 2
        }
    }

    private var identity: String {
        if let id { return "id:\(id)" }
        return ["text", header ?? "", details ?? "", url?.absoluteString ?? ""].joined(separator: "\u{1F}")
    }

    // MARK: - Codable

    private enum CodingKeys: String, CodingKey {
        case id
        case header = "alertHeaderText"
        case details = "alertDescriptionText"
        case url = "alertUrl"
        case severity = "alertSeverityLevel"
    }

    /// Reads the REST shape, `{alertHeaderText, alertDescriptionText, alertUrl}`,
    /// and the same keys written by `encode(to:)`.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            wireID: try container.decodeIfPresent(String.self, forKey: .id),
            headerText: try container.decodeIfPresent(String.self, forKey: .header),
            descriptionText: try container.decodeIfPresent(String.self, forKey: .details),
            urlString: try container.decodeIfPresent(String.self, forKey: .url),
            severityLevel: try container.decodeIfPresent(String.self, forKey: .severity)
        )
    }

    /// Writes the keys `init(from:)` reads. The text is written with `&`, `<` and `>`
    /// escaped: reading treats text as markup, so "Use <A>" written as is would read
    /// back as "Use".
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(id, forKey: .id)
        try container.encodeIfPresent(header.map(Self.escapingMarkup), forKey: .header)
        try container.encodeIfPresent(details.map(Self.escapingMarkup), forKey: .details)
        try container.encodeIfPresent(url?.absoluteString, forKey: .url)
        try container.encodeIfPresent(severity?.rawValue, forKey: .severity)
    }

    // MARK: - Wire values

    /// `&` first, so the `&` of an escape this adds is never escaped again.
    private static func escapingMarkup(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    private static func plainText(_ text: String?) -> String? {
        guard let text else { return nil }
        let plain = PlainText.from(html: text)
        return plain.isEmpty ? nil : plain
    }

    private static func webURL(_ url: URL) -> URL? {
        guard
            let scheme = url.scheme?.lowercased(),
            scheme == "http" || scheme == "https",
            url.host() != nil
        else {
            return nil
        }
        return url
    }
}
