import QuickLook
import SwiftUI
import UIKit

struct SharedFile: Identifiable {
    let id = UUID()
    let url: URL
}

struct ShareSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

struct ProjectView: View {
    let project: ScanProject
    let onContinue: () -> Void

    @EnvironmentObject private var store: ScanStore
    @Environment(\.dismiss) private var dismiss
    @State private var size: Int64 = 0
    @State private var photos = 0
    @State private var preview: URL?
    @State private var shared: SharedFile?
    @State private var working = false
    @State private var errorText: String?
    @State private var confirmDelete = false

    var body: some View {
        List {
            Section {
                LabeledContent("Map", value: project.folder)
                if project.kind != .lidar {
                    LabeledContent("Foto's", value: "\(photos)")
                }
                LabeledContent("Grootte", value: ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
            }
            Section {
                if project.kind == .precision {
                    Button("Extra ronde scannen", systemImage: "plus.circle", action: onContinue)
                }
                if FileManager.default.fileExists(atPath: project.model.path) {
                    Button("Model bekijken", systemImage: "cube") { preview = project.model }
                    Button("Model delen", systemImage: "square.and.arrow.up") { shared = SharedFile(url: project.model) }
                }
                Button {
                    export()
                } label: {
                    if working {
                        HStack {
                            ProgressView()
                            Text("Zip maken")
                        }
                    } else {
                        Label("Alles als zip delen", systemImage: "archivebox")
                    }
                }
                .disabled(working)
            } footer: {
                Text("Grote scans kopieer je sneller met de kabel, via bestandsdeling op je pc. Een zip heeft tijdelijk extra opslagruimte nodig.")
            }
            Section {
                Button("Scan verwijderen", systemImage: "trash", role: .destructive) { confirmDelete = true }
            }
        }
        .navigationTitle(project.kind.title)
        .navigationBarTitleDisplayMode(.inline)
        .quickLookPreview($preview)
        .sheet(item: $shared) { ShareSheet(url: $0.url) }
        .confirmationDialog("Deze scan definitief verwijderen?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Verwijderen", role: .destructive) {
                store.delete(project)
                dismiss()
            }
        }
        .alert("Er ging iets mis", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("Sluiten", role: .cancel) {}
        } message: {
            Text(errorText ?? "")
        }
        .task(id: store.revision) {
            let current = project
            let result = await Task.detached {
                (FileTools.size(of: current.url), FileTools.count(in: current.images))
            }.value
            size = result.0
            photos = result.1
        }
    }

    private func export() {
        working = true
        let folder = project.url
        Task {
            do {
                let url = try await Task.detached { try FileTools.zip(folder) }.value
                shared = SharedFile(url: url)
            } catch {
                errorText = error.localizedDescription
            }
            working = false
        }
    }
}
