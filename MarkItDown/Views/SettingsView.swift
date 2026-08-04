import SwiftUI

struct SettingsView: View {
    @AppStorage("concurrency") private var concurrency: Double = 4
    @AppStorage("outputStrategy") private var outputStrategy: OutputStrategy = .sameDirectory
    @AppStorage("autoOpenOutput") private var autoOpenOutput: Bool = false
    @AppStorage("sendNotification") private var sendNotification: Bool = true

    @State private var config = AdvancedSettingsConfig()

    // Track whether OCR package was detected on last check
    @State private var ocrDetected: Bool = false
    @State private var checkingOCR: Bool = false

    var body: some View {
        TabView {
            generalTab
                .tabItem { Label("General", systemImage: "gearshape") }

            advancedTab
                .tabItem { Label("Advanced", systemImage: "slider.horizontal.3") }
        }
        .frame(minWidth: 470, idealWidth: 470, minHeight: 420, idealHeight: 440)
        .onAppear {
            // Re-check OCR on settings open since packages may have changed
            checkOCRPackage()
        }
    }

    // MARK: - General Tab

    private var generalTab: some View {
        Form {
            Section {
                Picker("Output Strategy", selection: $outputStrategy) {
                    ForEach(OutputStrategy.allCases, id: \.self) { strategy in
                        Text(strategy.displayName).tag(strategy)
                    }
                }
            }

            Section {
                Slider(value: $concurrency, in: 1...8, step: 1) {
                    Text(String(format: String(localized: "Concurrency (%d)"), Int32(concurrency)))
                } minimumValueLabel: {
                    Text("1")
                } maximumValueLabel: {
                    Text("8")
                }
            }

            Section {
                Toggle("Open output directory automatically after conversion", isOn: $autoOpenOutput)
                Toggle("Send a system notification after conversion", isOn: $sendNotification)
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Advanced Tab

    private var advancedTab: some View {
        Form {
            // LLM Image Description
            Section {
                Toggle("Enable", isOn: $config.enableLLMDescription)

                if config.enableLLMDescription {
                    LabeledContent("OpenAI-compatible API Key") {
                        SecureField("", text: _llmApiKeyBinding)
                            .textContentType(.password)
                            .autocorrectionDisabled()
                            .frame(minWidth: 220)
                    }

                    Picker("Model", selection: $config.llmModel) {
                        Text("GPT-4o").tag("gpt-4o")
                        Text("GPT-4o Mini").tag("gpt-4o-mini")
                        Text("GPT-4 Turbo").tag("gpt-4-turbo")
                        Text("GPT-4").tag("gpt-4")
                        Text("GPT-3.5 Turbo").tag("gpt-3.5-turbo")
                    }
                    .pickerStyle(.menu)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Custom Prompt (leave empty for default)")
                            .font(.caption)
                            .foregroundColor(.secondary)

                        TextEditor(text: $config.customLLMPrompt)
                            .frame(minHeight: 70)
                            .overlay(
                                RoundedRectangle(cornerRadius: 6)
                                    .stroke(Color.secondary.opacity(0.3), lineWidth: 1)
                            )
                            .padding(2)
                            .help("This prompt is used only when LLM image description is enabled")
                    }
                    .padding(.top, 2)

                    if !config.llmKeyProvided {
                        SettingsStatusRow(level: .warning,
                                          text: "API Key is missing; LLM description will not work")
                    }
                }
            } footer: {
                Text("API keys are stored securely in the macOS Keychain and never written to plain-text files")
            }

            // OCR Plugin
            Section {
                Toggle("Enable", isOn: $config.enableOCR)
                    .disabled(!ocrDetected)

                if checkingOCR {
                    HStack(spacing: 6) {
                        ProgressView()
                            .scaleEffect(0.8)
                        Text("Checking for markitdown-ocr package…")
                            .font(.caption)
                    }
                    .foregroundColor(.secondary)
                } else if !ocrDetected {
                    SettingsStatusRow(level: .info,
                                      text: "markitdown-ocr package not found. Install it and restart for settings to take effect.")
                } else {
                    SettingsStatusRow(level: .success,
                                      text: "markitdown-ocr package is installed and ready")
                }
            }

            // Azure Document Intelligence
            Section {
                Toggle("Enable", isOn: $config.enableAzure)

                if config.enableAzure {
                    LabeledContent("Endpoint URL") {
                        TextField("", text: _azureEndpointBinding)
                            .autocorrectionDisabled()
                            .frame(minWidth: 220)
                            .help("e.g. https://<your-resource>.cognitiveservices.azure.com")
                    }

                    LabeledContent("Azure API Key") {
                        SecureField("", text: _azureApiKeyBinding)
                            .textContentType(.password)
                            .autocorrectionDisabled()
                            .frame(minWidth: 220)
                    }

                    if !config.azureKeyProvided {
                        SettingsStatusRow(level: .warning,
                                          text: "API Key is missing; Azure conversion will not work")
                    }
                }
            } footer: {
                Text("API keys are stored securely in the macOS Keychain")
            }
        }
        .formStyle(.grouped)
        .onChange(of: config.enableOCR) { _ in
            checkOCRPackage()
        }
    }

    // MARK: - OCR Detection

    private func checkOCRPackage() {
        checkingOCR = true
        DispatchQueue.global(qos: .userInitiated).async {
            let detected = config.ocrPackageInstalled
            DispatchQueue.main.async {
                ocrDetected = detected
                checkingOCR = false
            }
        }
    }

    // MARK: - Keychain-backed bindings

    /// Two-way binding for the LLM API Key SecureField.
    private var _llmApiKeyBinding: Binding<String> {
        Binding<String>(
            get: { config.llmApiKey ?? "" },
            set: {
                config.llmApiKey = $0.isEmpty ? nil : $0
            }
        )
    }

    /// Two-way binding for the Azure endpoint TextField.
    private var _azureEndpointBinding: Binding<String> {
        Binding<String>(
            get: { config.azureEndpoint },
            set: { config.azureEndpoint = $0 }
        )
    }

    /// Two-way binding for the Azure API Key SecureField.
    private var _azureApiKeyBinding: Binding<String> {
        Binding<String>(
            get: { config.azureApiKey ?? "" },
            set: {
                config.azureApiKey = $0.isEmpty ? nil : $0
            }
        )
    }
}

/// A compact icon + message row used for status hints (info / success / warning).
///
/// Provides a consistent visual language for OCR availability and missing-API-key
/// notices, instead of each caller mixing ad-hoc colors and symbols.
private struct SettingsStatusRow: View {
    enum Level {
        case info, warning, success

        var symbol: String {
            switch self {
            case .info: return "info.circle.fill"
            case .warning: return "exclamationmark.triangle.fill"
            case .success: return "checkmark.circle.fill"
            }
        }

        var color: Color {
            switch self {
            case .info: return .secondary
            case .warning: return .orange
            case .success: return .green
            }
        }
    }

    let level: Level
    let text: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: level.symbol)
                .foregroundColor(level.color)
            Text(text)
                .font(.caption)
                .foregroundColor(level.color)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
    }
}