import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @ObservedObject var viewModel: ConversionViewModel
    @State private var previewText: String?
    @State private var previewFileName: String?
    @State private var previewBaseURL: URL?
    @State private var previewDragOver = false

    var body: some View {
        VStack(spacing: 0) {
            toolbar

            if viewModel.files.isEmpty {
                emptyState
                    .onDrop(of: [.fileURL], isTargeted: $previewDragOver) { providers in
                        handleDrop(providers)
                        return true
                    }
            } else {
                FileListView(viewModel: viewModel, onPreview: showPreview)
                    .onDrop(of: [.fileURL], isTargeted: $previewDragOver) { providers in
                        handleDrop(providers)
                        return true
                    }
            }

            Divider()

            bottomBar
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            NotificationService.requestPermission()
        }
        .sheet(item: $previewText) { text in
            VStack(spacing: 0) {
                HStack {
                    Text(previewFileName ?? String(localized: "Markdown Preview"))
                        .font(.headline)
                    Spacer()
                    Button("Close") {
                        previewText = nil
                        previewFileName = nil
                        previewBaseURL = nil
                    }
                    .keyboardShortcut(.cancelAction)
                }
                .padding(12)
                .background(.regularMaterial)

                Divider()

                PreviewSheet(markdownText: text, baseURL: previewBaseURL)
            }
            .frame(minWidth: 600, minHeight: 400)
        }
        .overlay(alignment: .bottom) {
            if let toast = viewModel.toastMessage {
                Text(toast)
                    .font(.caption)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color(NSColor.controlBackgroundColor).opacity(0.9))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .shadow(radius: 2)
                    .padding(.bottom, 60)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: viewModel.toastMessage)
    }

    private var toolbar: some View {
        HStack(spacing: 12) {
            Text("MarkItDown")
                .font(.headline)

            Spacer()

            Button {
                viewModel.selectFiles()
            } label: {
                Label("Select Files", systemImage: "square.and.arrow.down")
            }

            Button {
                viewModel.selectFolder()
            } label: {
                Label("Select Folder", systemImage: "folder.badge.plus")
            }

            Spacer()

            Picker("Output Strategy", selection: $viewModel.outputStrategy) {
                Text("Original Directory").tag(OutputStrategy.sameDirectory)
                Text("Custom Directory").tag(OutputStrategy.customDirectory)
                Text("Custom Directory + Preserve Structure").tag(OutputStrategy.customDirectoryPreserveStructure)
            }
            .frame(width: 200)

            if viewModel.outputStrategy != .sameDirectory {
                Button {
                    viewModel.selectOutputDirectory()
                } label: {
                    Image(systemName: "folder.badge.plus")
                }
            }

            if let dir = viewModel.customOutputDirectory {
                Text(dir.lastPathComponent)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }

            settingsButton
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.regularMaterial)
    }

    @ViewBuilder
    private var settingsButton: some View {
        if #available(macOS 14.0, *) {
            ModernSettingsButton()
        } else {
            LegacySettingsButton()
        }
    }
    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "square.and.arrow.down")
                .font(.system(size: 48))
                .foregroundColor(previewDragOver ? .accentColor : .secondary)
                .scaleEffect(previewDragOver ? 1.1 : 1.0)

            Text("No Files")
                .font(.title3)
                .foregroundColor(previewDragOver ? .accentColor : .secondary)
            Text(previewDragOver
                ? String(localized: "Release to Add Files")
                : String(localized: "Drag and drop files, or click \"Select Files\" to add"))
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .transition(.opacity.combined(with: .scale(scale: 0.95)))
    }

    private var bottomBar: some View {
        HStack(spacing: 12) {
            if viewModel.isConverting {
                ProgressView(value: viewModel.progress)
                    .progressViewStyle(.linear)
                    .frame(width: 120)
            }

            Text(viewModel.progressText)
                .font(.caption)
                .foregroundColor(.secondary)

            Spacer()

            if viewModel.isConverting {
                Text("Elapsed: \(viewModel.elapsedTimeString)")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Button("Clear List") {
                viewModel.clearFiles()
            }
            .disabled(viewModel.files.isEmpty)

            Button(viewModel.isConverting ? String(localized: "Converting…") : String(localized: "Convert All")) {
                viewModel.startConversion()
            }
            .disabled(viewModel.files.isEmpty || viewModel.isConverting)
            .buttonStyle(.borderedProminent)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.regularMaterial)
    }

    func showPreview(for file: FileItem) {
        guard let outputURL = file.outputURL,
              let content = try? String(contentsOf: outputURL, encoding: .utf8) else { return }
        previewFileName = file.outputFileName
        previewBaseURL = outputURL.deletingLastPathComponent()
        previewText = content
    }

    private func handleDrop(_ providers: [NSItemProvider]) {
        let group = DispatchGroup()
        var urls: [URL] = []

        for provider in providers {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { data, _ in
                defer { group.leave() }
                guard let data = data as? Data,
                      let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
                urls.append(url)
            }
        }

        group.notify(queue: .main) {
            viewModel.addFilesFromURLs(urls)
        }
    }
}

extension String: @retroactive Identifiable {
    public var id: String { self }
}

@available(macOS 14.0, *)
private struct ModernSettingsButton: View {
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Button {
            openSettings()
        } label: {
            Image(systemName: "gearshape")
        }
    }
}

private struct LegacySettingsButton: View {
    var body: some View {
        Button {
            NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
        } label: {
            Image(systemName: "gearshape")
        }
    }
}
