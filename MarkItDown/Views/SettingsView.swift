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
        .frame(width: 450, height: 380)
        .onAppear {
            // Re-check OCR on settings open since packages may have changed
            checkOCRPackage()
        }
    }

    // MARK: - General Tab

    private var generalTab: some View {
        Form {
            Picker("Output Strategy", selection: $outputStrategy) {
                ForEach(OutputStrategy.allCases, id: \.self) { strategy in
                    Text(strategy.displayName).tag(strategy)
                }
            }

            Slider(value: $concurrency, in: 1...8, step: 1) {
                Text(String(format: String(localized: "Concurrency (%d)"), Int32(concurrency)))
            } minimumValueLabel: {
                Text("1")
            } maximumValueLabel: {
                Text("8")
            }

            Toggle("Open output directory automatically after conversion", isOn: $autoOpenOutput)
            Toggle("Send a system notification after conversion", isOn: $sendNotification)
        }
        .padding(20)
    }

    // MARK: - Advanced Tab

    private var advancedTab: some View {
        Form {
            // LLM Image Description
            Section("LLM Image Description") {
                Toggle("Enable", isOn: $config.enableLLMDescription)

                if config.enableLLMDescription {
                    SecureField("OpenAI-compatible API Key", text: _llmApiKeyBinding)
                        .textContentType(.password)
                        .autocorrectionDisabled()
                        .help("API keys are stored securely in the macOS Keychain and never written to plain-text files")

                    Picker("Model", selection: $config.llmModel) {
                        Text("GPT-4o").tag("gpt-4o")
                        Text("GPT-4o Mini").tag("gpt-4o-mini")
                        Text("GPT-4 Turbo").tag("gpt-4-turbo")
                        Text("GPT-4").tag("gpt-4")
                        Text("GPT-3.5 Turbo").tag("gpt-3.5-turbo")
                    }
                    .pickerStyle(.menu)

                    Text("Custom Prompt (leave empty for default)")
                        .font(.caption)
                        .foregroundColor(.secondary)

                    TextEditor(text: $config.customLLMPrompt)
                        .frame(height: 80)
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .stroke(Color.secondary.opacity(0.3), lineWidth: 1)
                        )
                        .help("This prompt is used only when LLM image description is enabled")
                    }

                if config.enableLLMDescription && !config.llmKeyProvided {
                    HStack(spacing: 4) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundColor(.orange)
                        Text("API Key is missing; LLM description will not work")
                            .font(.caption)
                            .foregroundColor(.orange)
                    }
                    .padding(.horizontal, 4)
                }
            }

            // OCR Plugin
            Section("OCR Plugin") {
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
                    HStack(spacing: 6) {
                        Image(systemName: "info.circle.fill")
                            .foregroundColor(.gray)
                        Text("markitdown-ocr package not found. Install it and restart for settings to take effect.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .padding(.horizontal, 4)
                } else {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundColor(.green)
                        Text("markitdown-ocr package is installed and ready")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .padding(.horizontal, 4)
                }
            }

            // Azure Document Intelligence
            Section("Azure Document Intelligence") {
                Toggle("Enable", isOn: $config.enableAzure)

                if config.enableAzure {
                    TextField("Endpoint URL", text: _azureEndpointBinding)
                        .textContentType(.password)
                        .autocorrectionDisabled()
                        .help("e.g. https://<your-resource>.cognitiveservices.azure.com")

                    SecureField("Azure API Key", text: _azureApiKeyBinding)
                        .textContentType(.password)
                        .autocorrectionDisabled()
                        .help("API keys are stored securely in the macOS Keychain")

                    if !config.azureKeyProvided {
                        HStack(spacing: 4) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundColor(.orange)
                            Text("API Key is missing; Azure conversion will not work")
                                .font(.caption)
                                .foregroundColor(.orange)
                        }
                        .padding(.horizontal, 4)
                    }
                }
            }
        }
        .padding(20)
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
