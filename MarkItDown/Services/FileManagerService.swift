import Foundation
import UniformTypeIdentifiers

struct FileManagerService {
    static let supportedExtensions: Set<String> = [
        "pdf", "docx", "doc", "pptx", "ppt", "xlsx", "xls",
        "csv", "json", "xml", "html", "htm",
        "jpg", "jpeg", "png", "gif", "bmp", "tiff",
        "wav", "mp3", "epub", "zip", "msg", "eml"
    ]

    static let supportedUTTypes: [UTType] = {
        var types: [UTType] = []
        for ext in supportedExtensions {
            if let utType = UTType(filenameExtension: ext) {
                types.append(utType)
            }
        }
        return types
    }()

    static func isSupportedFormat(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return supportedExtensions.contains(ext)
    }

    func processURLs(_ urls: [URL]) -> [FileItem] {
        var items: [FileItem] = []
        for url in urls {
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }

            if isDir.boolValue {
                items.append(contentsOf: scanDirectory(url))
            } else {
                items.append(FileItem(url: url))
            }
        }
        return items
    }

    private func scanDirectory(_ directoryURL: URL) -> [FileItem] {
        guard let enumerator = FileManager.default.enumerator(
            at: directoryURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        var items: [FileItem] = []
        for case let url as URL in enumerator {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue {
                if Self.isSupportedFormat(url) {
                    items.append(FileItem(url: url))
                }
            }
        }
        return items
    }

    static func isDirectoryWritable(_ url: URL) -> Bool {
        let probeURL = url.appendingPathComponent(".markitdown-write-probe-\(UUID().uuidString)")
        guard FileManager.default.createFile(atPath: probeURL.path, contents: Data()) else {
            return false
        }
        do {
            try FileManager.default.removeItem(at: probeURL)
            return true
        } catch {
            return false
        }
    }

    func resolveOutputURL(for file: FileItem, strategy: OutputStrategy, outputDirectory: URL?, sourceBaseDirectory: URL?) -> URL? {
        let sourceDir = file.url.deletingLastPathComponent()
        let fallback = sourceDir.appendingPathComponent(file.outputFileName)

        switch strategy {
        case .sameDirectory:
            return fallback

        case .customDirectory:
            guard let outputDirectory, Self.isDirectoryWritable(outputDirectory) else { return fallback }
            return outputDirectory.appendingPathComponent(file.outputFileName)

        case .customDirectoryPreserveStructure:
            guard let outputDirectory, Self.isDirectoryWritable(outputDirectory) else { return fallback }
            guard let base = sourceBaseDirectory else { return fallback }
            let relativePath = file.url.deletingLastPathComponent().path
                .replacingOccurrences(of: base.path + "/", with: "")
                .replacingOccurrences(of: base.path, with: "")
            let outputDir = outputDirectory.appendingPathComponent(relativePath)
            try? FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)
            return outputDir.appendingPathComponent(file.outputFileName)
        }
    }

    func writeMarkdown(_ content: String, to url: URL) throws {
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try content.write(to: url, atomically: true, encoding: .utf8)
    }
}
