import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var store: ScanStore
    @State private var active: ScanProject?
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            List {
                Section("Nieuwe scan") {
                    ForEach(ScanKind.allCases) { kind in
                        Button {
                            start(kind)
                        } label: {
                            HStack(spacing: 14) {
                                Image(systemName: kind.icon)
                                    .font(.title2)
                                    .frame(width: 34)
                                    .foregroundStyle(.teal)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(kind.title).font(.headline).foregroundStyle(.white)
                                    Text(kind.detail).font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
                Section("Mijn scans") {
                    if store.projects.isEmpty {
                        Text("Nog geen scans").foregroundStyle(.secondary)
                    }
                    ForEach(store.projects) { project in
                        NavigationLink {
                            ProjectView(project: project) { active = project }
                        } label: {
                            VStack(alignment: .leading) {
                                Text(project.kind.title)
                                Text(project.created.formatted(date: .abbreviated, time: .shortened))
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("PrecisieScan")
            .onAppear { store.reload() }
        }
        .fullScreenCover(item: $active, onDismiss: { store.removeEmpty() }) { project in
            switch project.kind {
            case .precision: PrecisionView(project: project)
            case .object: ObjectScanView(project: project)
            case .lidar: LidarView(project: project)
            }
        }
        .alert("Er ging iets mis", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("Sluiten", role: .cancel) {}
        } message: {
            Text(errorText ?? "")
        }
    }

    private func start(_ kind: ScanKind) {
        do {
            active = try store.create(kind)
        } catch {
            errorText = error.localizedDescription
        }
    }
}
