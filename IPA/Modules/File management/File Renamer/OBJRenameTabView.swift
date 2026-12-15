//  OBJRenameTabView.swift
//  View providing a UI for renaming folders, files, and OBJ/MTL content by replacing a given string.

import SwiftUI

struct OBJRenameTabView: View {
    @EnvironmentObject var viewModel: OBJRenamerViewModel
    @State private var confirmRename = false

    var body: some View {
        VStack(spacing: 15) {
            // Folder selection
            HStack {
                Button("Select Folder") {
                    viewModel.folder = selectFolder()
                }
                if let url = viewModel.folder {
                    Text(url.path).textSelection(.enabled)
                        .foregroundColor(.secondary)
                }
            }

            // Old name input
            HStack {
                Text("Old name:")
                TextField("Old name", text: $viewModel.oldName)
                    .textFieldStyle(RoundedBorderTextFieldStyle())
            }

            // New name input
            HStack {
                (Text("New name") + Text(":"))
                TextField("New name", text: $viewModel.newName)
                    .textFieldStyle(RoundedBorderTextFieldStyle())
            }

            HStack {
                Button("Preview") { viewModel.preview() }
                Button("Rename…") { viewModel.preview(); confirmRename = true }
                    .disabled(viewModel.folder == nil || viewModel.oldName.isEmpty || viewModel.newName.isEmpty)
            }
            Text("A backup of the original folder is kept next to the renamed folder.")
                .foregroundColor(.secondary)
                .font(.caption)
                .padding(.top)

            // Display renaming results
            ScrollView {
                Text(viewModel.resultText)
                    .padding()
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            Spacer()
        }
        .padding()
        .alert("Rename files and folders?", isPresented: $confirmRename) {
            Button("Cancel", role: .cancel) {}
            Button("Rename", role: .destructive) { viewModel.rename() }
        } message: {
            Text("Review the preview. Files and folders will be renamed and OBJ and MTL contents may be changed. A backup will be created.")
        }
    }

    // Opens a folder selection dialog
    private func selectFolder() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        return (panel.runModal() == .OK) ? panel.url : nil
    }
}
