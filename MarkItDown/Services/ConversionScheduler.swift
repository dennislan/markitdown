import Foundation

struct ConversionConfig {
    let outputStrategy: OutputStrategy
    let customOutputDirectory: URL?
    let sourceBaseDirectory: URL?
    let concurrency: Int

    // Advanced settings
    let enableLLM: Bool
    let llmBaseUrl: String
    let llmApiKey: String?
    let llmModel: String
    let enableOCR: Bool
    let enableImageExtraction: Bool
    let enableAzure: Bool
    let azureEndpoint: String?
    let azureApiKey: String?
    let customLLMPrompt: String

    init(outputStrategy: OutputStrategy = .sameDirectory,
         customOutputDirectory: URL? = nil,
         sourceBaseDirectory: URL? = nil,
         concurrency: Int = 4,
         enableLLM: Bool = false,
         llmBaseUrl: String = "",
         llmApiKey: String? = nil,
         llmModel: String = "gpt-4o",
         enableOCR: Bool = false,
         enableImageExtraction: Bool = true,
         enableAzure: Bool = false,
         azureEndpoint: String? = nil,
         azureApiKey: String? = nil,
         customLLMPrompt: String = "") {
        self.outputStrategy = outputStrategy
        self.customOutputDirectory = customOutputDirectory
        self.sourceBaseDirectory = sourceBaseDirectory
        self.concurrency = max(1, min(8, concurrency))
        self.enableLLM = enableLLM
        self.llmBaseUrl = llmBaseUrl
        self.llmApiKey = llmApiKey
        self.llmModel = llmModel
        self.enableOCR = enableOCR
        self.enableImageExtraction = enableImageExtraction
        self.enableAzure = enableAzure
        self.azureEndpoint = azureEndpoint
        self.azureApiKey = azureApiKey
        self.customLLMPrompt = customLLMPrompt
    }
}

actor ConversionScheduler {
    private let proxy = MarkItDownProxy()
    private let fileManager = FileManagerService()

    func convert(files: [FileItem], config: ConversionConfig,
                 onStatusUpdate: @escaping @Sendable (UUID, ConversionStatus, URL?, String?) -> Void) async {
        let semaphore = AsyncSemaphore(value: config.concurrency)

        await withTaskGroup(of: Void.self) { group in
            for file in files {
                let config = config
                group.addTask {
                    await semaphore.wait()
                    defer { semaphore.signal() }

                    await MainActor.run {
                        onStatusUpdate(file.id, .converting, nil, nil)
                    }

                    do {
                        guard let outputURL = self.fileManager.resolveOutputURL(
                            for: file, strategy: config.outputStrategy,
                            outputDirectory: config.customOutputDirectory,
                            sourceBaseDirectory: config.sourceBaseDirectory
                        ) else {
                            await MainActor.run {
                                onStatusUpdate(file.id, .failed, nil, String(localized: "Could not determine output path"))
                            }
                            return
                        }

                        let imagesDir = config.enableImageExtraction
                            ? outputURL.deletingLastPathComponent().appendingPathComponent("images").path
                            : nil
                        let imagePrefix = Self.imagePrefix(for: file)

                        let markdown = try await self._convertWithOptions(
                            file.url.path,
                            config: config,
                            imageOutputDirectory: imagesDir,
                            imageFilePrefix: imagePrefix
                        )

                        try self.fileManager.writeMarkdown(markdown, to: outputURL)

                        await MainActor.run {
                            onStatusUpdate(file.id, .completed, outputURL, nil)
                        }
                    } catch {
                        await MainActor.run {
                            onStatusUpdate(file.id, .failed, nil, error.localizedDescription)
                        }
                    }
                }
            }
        }
    }

    private func _convertWithOptions(
        _ filePath: String,
        config: ConversionConfig,
        imageOutputDirectory: String? = nil,
        imageFilePrefix: String = ""
    ) async throws -> String {
        // If any advanced option is enabled, use the advanced path
        let anyAdvancedEnabled = config.enableLLM && config.llmApiKey != nil && !config.llmApiKey!.isEmpty
            || (config.enableAzure && config.azureApiKey != nil && !config.azureApiKey!.isEmpty)

        if anyAdvancedEnabled {
            return try await self.proxy.convertFileWithOptions(
                filePath,
                enableLLM: config.enableLLM,
                llmBaseUrl: config.llmBaseUrl,
                llmApiKey: config.llmApiKey,
                llmModel: config.llmModel,
                enableOCR: config.enableOCR,
                enableAzure: config.enableAzure,
                azureEndpoint: config.azureEndpoint,
                azureApiKey: config.azureApiKey,
                customPrompt: config.customLLMPrompt,
                imageOutputDirectory: imageOutputDirectory,
                imageFilePrefix: imageFilePrefix
            )
        }

        // Fallback to basic conversion
        return try await self.proxy.convertFile(
            filePath,
            enableOCR: config.enableOCR,
            imageOutputDirectory: imageOutputDirectory,
            imageFilePrefix: imageFilePrefix
        )
    }

    // Unique per source file: basename + 8-hex FNV-1a digest of the absolute path,
    // so same-basename files from different directories don't collide on image names.
    private static func imagePrefix(for file: FileItem) -> String {
        let baseName = file.url.deletingPathExtension().lastPathComponent
        return "\(baseName)-\(fnv1aHex(file.url.path))"
    }

    // FNV-1a 32-bit, deterministic across runs (unlike String.hashValue).
    private static func fnv1aHex(_ string: String) -> String {
        var hash: UInt32 = 2166136261
        let prime: UInt32 = 16777619
        for byte in string.utf8 {
            hash ^= UInt32(byte)
            hash = hash &* prime
        }
        return String(format: "%08x", hash)
    }
}
