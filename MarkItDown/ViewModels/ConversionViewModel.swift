import SwiftUI
import AppKit

class ConversionViewModel: ObservableObject {
    @Published var files: [FileItem] = []
    @Published var outputStrategy: OutputStrategy = .sameDirectory {
        didSet { UserDefaults.standard.set(outputStrategy.rawValue, forKey: "outputStrategy") }
    }
    @Published var customOutputDirectory: URL?
    @Published var authorizedOutputDirectory: URL?
    @Published var isConverting = false
    @Published var startTime: Date?
    @Published var toastMessage: String?

    private let scheduler = ConversionScheduler()
    private let fileManager = FileManagerService()

    init() {
        if let saved = UserDefaults.standard.string(forKey: "outputStrategy"),
           let strategy = OutputStrategy(rawValue: saved) {
            self.outputStrategy = strategy
        }
        // Restore the previously chosen path for display, but never treat it as
        // authorized — the sandbox session grant must be re-established by the user.
        if let savedPath = UserDefaults.standard.string(forKey: "authorizedOutputDirectory") {
            self.customOutputDirectory = URL(fileURLWithPath: savedPath)
        } else if let savedPath = UserDefaults.standard.url(forKey: "customOutputDirectory") {
            self.customOutputDirectory = savedPath
        }
    }

    var progress: Double {
        guard !files.isEmpty else { return 0 }
        let completed = files.filter { $0.status == .completed || $0.status == .failed }.count
        return Double(completed) / Double(files.count)
    }

    var progressText: String {
        let completed = files.filter { $0.status == .completed }.count
        let failed = files.filter { $0.status == .failed }.count
        let total = files.count
        if total == 0 { return "" }
        var text = String(localized: "\(completed)/\(total) completed")
        if failed > 0 { text += String(localized: " (\(failed) failed)") }
        if isConverting {
            let pct = Int(progress * 100)
            text += String(localized: " (\(pct)%)")
        }
        return text
    }

    var elapsedTimeString: String {
        guard let start = startTime else { return "0s" }
        let interval = Date().timeIntervalSince(start)
        let minutes = Int(interval) / 60
        let seconds = Int(interval) % 60
        return minutes > 0 ? "\(minutes)m \(seconds)s" : "\(seconds)s"
    }

    func addFilesFromURLs(_ urls: [URL]) {
        let newItems = fileManager.processURLs(urls)
        let existingPaths = Set(files.map { $0.url.resolvingSymlinksInPath().path })
        let uniqueItems = newItems.filter { !existingPaths.contains($0.url.resolvingSymlinksInPath().path) }

        if uniqueItems.count < newItems.count {
            let skipped = newItems.count - uniqueItems.count
            showToast(String(localized: "Skipped \(skipped) duplicate files"))
        }

        let validItems = uniqueItems.filter { FileManagerService.isSupportedFormat($0.url) }
        let unsupportedSkipped = uniqueItems.count - validItems.count
        if unsupportedSkipped > 0 {
            showToast(String(localized: "Skipped \(unsupportedSkipped) unsupported formats"))
        }

        files.append(contentsOf: validItems)
    }

    func selectFiles() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = FileManagerService.supportedUTTypes

        guard panel.runModal() == .OK else { return }
        addFilesFromURLs(panel.urls)
    }

    func selectFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false

        guard panel.runModal() == .OK, let url = panel.urls.first else { return }
        authorizedOutputDirectory = url
        addFilesFromURLs([url])
    }

    func selectOutputDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false

        guard panel.runModal() == .OK, let url = panel.urls.first else { return }
        customOutputDirectory = url
        authorizedOutputDirectory = url
        UserDefaults.standard.set(url.path, forKey: "authorizedOutputDirectory")
        UserDefaults.standard.set(url, forKey: "customOutputDirectory")
    }

    func startConversion() {
        guard !files.isEmpty, !isConverting else { return }

        let pendingFiles = files.filter { $0.status == .pending || $0.status == .failed }
        guard !pendingFiles.isEmpty else { return }

        // All strategies resolve their output under the unified sandbox-authorized directory.
        guard let outputDirectory = resolveAuthorizedOutputDirectory() else { return }

        isConverting = true
        startTime = Date()

        let sourceBase = inferSourceBaseDirectory(from: pendingFiles)

        // Read advanced settings
        let advConfig = AdvancedSettingsConfig()

        let config = ConversionConfig(
            outputStrategy: outputStrategy,
            customOutputDirectory: outputDirectory,
            sourceBaseDirectory: sourceBase,
            concurrency: Int(UserDefaults.standard.double(forKey: "concurrency").rounded()),
            enableLLM: advConfig.enableLLM,
            llmBaseUrl: advConfig.llmBaseUrl,
            llmApiKey: advConfig.llmApiKey,
            llmModel: advConfig.llmModel,
            enableOCR: advConfig.enableOCR,
            enableImageExtraction: advConfig.enableImageExtraction,
            enableAzure: advConfig.enableAzure,
            azureEndpoint: advConfig.enableAzure ? advConfig.azureEndpoint : nil,
            azureApiKey: advConfig.enableAzure ? advConfig.azureApiKey : nil,
            customLLMPrompt: advConfig.customLLMPrompt
        )

        Task { @MainActor in
            await scheduler.convert(files: pendingFiles, config: config) { [weak self] itemId, status, outputURL, error in
                guard let self else { return }
                guard let index = self.files.firstIndex(where: { $0.id == itemId }) else { return }
                var file = self.files[index]
                file.status = status
                file.outputURL = outputURL
                file.errorMessage = error
                self.files[index] = file
                self.objectWillChange.send()

                if self.files.allSatisfy({ $0.status == .completed || $0.status == .failed }) {
                    self.isConverting = false

                    if UserDefaults.standard.bool(forKey: "autoOpenOutput") {
                        self.openOutputFolder()
                    }

                    if UserDefaults.standard.bool(forKey: "sendNotification") {
                        let completed = self.files.filter { $0.status == .completed }.count
                        let failed = self.files.filter { $0.status == .failed }.count
                        NotificationService.send(title: String(localized: "Conversion Finished"), body: String(localized: "Succeeded: \(completed)") + (failed > 0 ? ", " + String(localized: "Failed: \(failed)") : ""))
                    }
                }
            }
        }
    }

    func retryFile(_ file: FileItem) {
        guard let index = files.firstIndex(where: { $0.id == file.id }) else { return }
        var updated = files[index]
        updated.status = .pending
        updated.errorMessage = nil
        files[index] = updated
        objectWillChange.send()

        if !isConverting {
            startConversion()
        }
    }

    func removeFile(_ file: FileItem) {
        files.removeAll { $0.id == file.id }
    }

    func clearFiles() {
        if isConverting { return }
        files.removeAll()
        startTime = nil
    }

    func openOutputFolder() {
        if let dir = authorizedOutputDirectory {
            NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: dir.path)
        } else if let firstCompleted = files.first(where: { $0.status == .completed && $0.outputURL != nil }),
                  let outputURL = firstCompleted.outputURL {
            NSWorkspace.shared.activateFileViewerSelecting([outputURL])
        }
    }

    /// Returns the sandbox-authorized output directory, prompting the user to
    /// select one when it is missing or no longer writable.
    private func resolveAuthorizedOutputDirectory() -> URL? {
        if let dir = authorizedOutputDirectory, FileManagerService.isDirectoryWritable(dir) {
            return dir
        }

        let alert = NSAlert()
        alert.alertStyle = .warning
        if let dir = authorizedOutputDirectory, !FileManagerService.isDirectoryWritable(dir) {
            alert.messageText = String(localized: "Output directory is not accessible. Please choose it again.")
        } else {
            alert.messageText = String(localized: "An output directory is required before conversion.")
        }
        alert.addButton(withTitle: String(localized: "Choose Output Folder"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        if alert.runModal() == .alertFirstButtonReturn {
            selectOutputDirectory()
        }
        return nil
    }

    private func showToast(_ message: String) {
        toastMessage = message
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            self?.toastMessage = nil
        }
    }

    private func inferSourceBaseDirectory(from files: [FileItem]) -> URL? {
        guard !files.isEmpty else { return nil }
        let directories = Set(files.map { $0.url.deletingLastPathComponent() })
        if directories.count == 1 { return directories.first }
        var common = files[0].url.deletingLastPathComponent().path
        for file in files.dropFirst() {
            let dir = file.url.deletingLastPathComponent().path
            while !dir.hasPrefix(common) && !common.isEmpty {
                common = String(common.dropLast(1))
            }
        }
        return common.isEmpty ? nil : URL(fileURLWithPath: common)
    }
}
