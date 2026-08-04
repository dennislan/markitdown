import Foundation

enum OutputStrategy: String, CaseIterable, Codable {
    case sameDirectory
    case customDirectory
    case customDirectoryPreserveStructure

    var displayName: String {
        switch self {
        case .sameDirectory: return String(localized: "Original Directory")
        case .customDirectory: return String(localized: "Custom Directory")
        case .customDirectoryPreserveStructure: return String(localized: "Custom Directory + Preserve Structure")
        }
    }
}
