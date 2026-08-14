import Foundation

/// Centralized configuration for advanced settings (LLM, OCR, Azure).
///
/// All values are stored in UserDefaults under the app's standard suite.
struct AdvancedSettingsConfig {

    // MARK: - UserDefaults keys

    private enum UDKey: String {
        case enableLLM
        case llmBaseUrl
        case llmModel
        case llmApiKey
        case enableOCR
        case enableImageExtraction
        case enableAzure
        case azureEndpoint
        case azureApiKey
        case customLLMPrompt
    }

    // MARK: - LLM Image Description

    /// Whether LLM-based image description is enabled.
    var enableLLM: Bool {
        get { UserDefaults.standard.bool(forKey: UDKey.enableLLM.rawValue) }
        set { UserDefaults.standard.set(newValue, forKey: UDKey.enableLLM.rawValue) }
    }

    /// Optional OpenAI-compatible base URL (e.g. "https://api.deepseek.com").
    /// Empty string means use the default OpenAI endpoint.
    var llmBaseUrl: String {
        get { UserDefaults.standard.string(forKey: UDKey.llmBaseUrl.rawValue) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: UDKey.llmBaseUrl.rawValue) }
    }

    /// Selected LLM model identifier (e.g. "deepseek-chat", "gpt-4o").
    var llmModel: String {
        get { UserDefaults.standard.string(forKey: UDKey.llmModel.rawValue) ?? "gpt-4o" }
        set { UserDefaults.standard.set(newValue, forKey: UDKey.llmModel.rawValue) }
    }

    /// OpenAI-compatible API Key, persisted in UserDefaults.
    var llmApiKey: String? {
        get { UserDefaults.standard.string(forKey: UDKey.llmApiKey.rawValue) }
        set { UserDefaults.standard.set(newValue, forKey: UDKey.llmApiKey.rawValue) }
    }

    // MARK: - OCR Plugin

    /// Whether on-device Vision OCR fallback is enabled.
    var enableOCR: Bool {
        get {
            if UserDefaults.standard.object(forKey: UDKey.enableOCR.rawValue) == nil { return true }
            return UserDefaults.standard.bool(forKey: UDKey.enableOCR.rawValue)
        }
        set { UserDefaults.standard.set(newValue, forKey: UDKey.enableOCR.rawValue) }
    }

    /// Whether image extraction is enabled.
    var enableImageExtraction: Bool {
        get {
            if UserDefaults.standard.object(forKey: UDKey.enableImageExtraction.rawValue) == nil { return true }
            return UserDefaults.standard.bool(forKey: UDKey.enableImageExtraction.rawValue)
        }
        set { UserDefaults.standard.set(newValue, forKey: UDKey.enableImageExtraction.rawValue) }
    }

    // MARK: - Azure Document Intelligence

    /// Whether Azure Document Intelligence is enabled.
    var enableAzure: Bool {
        get { UserDefaults.standard.bool(forKey: UDKey.enableAzure.rawValue) }
        set { UserDefaults.standard.set(newValue, forKey: UDKey.enableAzure.rawValue) }
    }

    /// Azure Document Intelligence endpoint URL (e.g. "https://<resource>.cognitiveservices.azure.com/documentintelligence").
    var azureEndpoint: String {
        get { UserDefaults.standard.string(forKey: UDKey.azureEndpoint.rawValue) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: UDKey.azureEndpoint.rawValue) }
    }

    /// Azure API Key, persisted in UserDefaults.
    var azureApiKey: String? {
        get { UserDefaults.standard.string(forKey: UDKey.azureApiKey.rawValue) }
        set { UserDefaults.standard.set(newValue, forKey: UDKey.azureApiKey.rawValue) }
    }

    // MARK: - Custom LLM Prompt

    /// Custom prompt text for LLM image description. Empty string means default prompt.
    var customLLMPrompt: String {
        get { UserDefaults.standard.string(forKey: UDKey.customLLMPrompt.rawValue) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: UDKey.customLLMPrompt.rawValue) }
    }

    // MARK: - Convenience checks

    /// Returns the API Key for Azure Document Intelligence if Azure is enabled and a key exists.
    var azureKeyProvided: Bool {
        return azureApiKey != nil && !azureApiKey!.isEmpty
    }

    /// Returns whether the LLM API key is configured.
    var llmKeyProvided: Bool {
        return llmApiKey != nil && !llmApiKey!.isEmpty
    }

    /// Returns whether a custom base URL has been configured.
    var llmBaseUrlProvided: Bool {
        return !llmBaseUrl.isEmpty
    }

}
