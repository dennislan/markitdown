import SwiftUI

struct MarkItDownCommands: Commands {
    @ObservedObject var viewModel: ConversionViewModel

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Open Files…") {
                viewModel.selectFiles()
            }
            .keyboardShortcut("o", modifiers: .command)

            Button("Open Folder…") {
                viewModel.selectFolder()
            }
            .keyboardShortcut("o", modifiers: [.command, .shift])
        }

        CommandMenu("Convert") {
            Button("Start Conversion") {
                viewModel.startConversion()
            }
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(viewModel.files.isEmpty || viewModel.isConverting)

            Button("Clear List") {
                viewModel.clearFiles()
            }
            .keyboardShortcut(.delete, modifiers: .command)
            .disabled(viewModel.files.isEmpty)
        }
    }
}
