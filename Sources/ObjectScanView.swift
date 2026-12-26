import QuickLook
import RealityKit
import SwiftUI

@MainActor
final class ObjectScanModel: ObservableObject {
    enum Phase {
        case starting
        case capturing
        case captured
        case building
        case done
        case failed
    }

    @Published private(set) var phase: Phase = .starting
    @Published private(set) var session: ObjectCaptureSession?
    @Published private(set) var progress = 0.0
    @Published private(set) var message = ""

    let project: ScanProject
    private var watcher: Task<Void, Never>?
    private var builder: Task<Void, Never>?

    init(project: ScanProject) {
        self.project = project
    }

    func open() {
        guard session == nil, phase == .starting else { return }
        guard ObjectCaptureSession.isSupported else {
            message = "Objectscan wordt niet ondersteund op dit toestel."
            phase = .failed
            return
        }
        UIApplication.shared.isIdleTimerDisabled = true
        let capture = ObjectCaptureSession()
        var configuration = ObjectCaptureSession.Configuration()
        configuration.checkpointDirectory = project.checkpoints
        configuration.isOverCaptureEnabled = true
        capture.start(imagesDirectory: project.images, configuration: configuration)
        session = capture
        phase = .capturing
        watcher = Task { [weak self] in
            for await state in capture.stateUpdates {
                guard let self, !Task.isCancelled else { return }
                if case .completed = state {
                    self.session = nil
                    self.phase = .captured
                    return
                }
                if case .failed(let error) = state {
                    self.session = nil
                    self.message = error.localizedDescription
                    self.phase = .failed
                    return
                }
            }
        }
    }

    func close() {
        watcher?.cancel()
        builder?.cancel()
        session?.cancel()
        session = nil
        UIApplication.shared.isIdleTimerDisabled = false
    }

    func build() {
        phase = .building
        progress = 0
        let project = project
        builder = Task { [weak self] in
            do {
                var configuration = PhotogrammetrySession.Configuration()
                configuration.checkpointDirectory = project.checkpoints
                let reconstruction = try PhotogrammetrySession(input: project.images, configuration: configuration)
                try reconstruction.process(requests: [.modelFile(url: project.model)])
                for try await output in reconstruction.outputs {
                    guard let self else { return }
                    switch output {
                    case .requestProgress(_, let fraction):
                        self.progress = fraction
                    case .requestError(_, let error):
                        throw error
                    case .processingComplete:
                        self.phase = .done
                        return
                    case .processingCancelled:
                        return
                    default:
                        break
                    }
                }
            } catch {
                self?.message = error.localizedDescription
                self?.phase = .failed
            }
        }
    }
}

struct ObjectScanView: View {
    @StateObject private var model: ObjectScanModel
    @Environment(\.dismiss) private var dismiss
    @State private var preview: URL?

    init(project: ScanProject) {
        _model = StateObject(wrappedValue: ObjectScanModel(project: project))
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let session = model.session {
                CaptureScreen(session: session)
            } else {
                resultScreen
            }
        }
        .overlay(alignment: .topLeading) {
            Button("Sluiten") { dismiss() }
                .buttonStyle(.bordered)
                .padding()
        }
        .tint(.teal)
        .quickLookPreview($preview)
        .onAppear { model.open() }
        .onDisappear { model.close() }
    }

    @ViewBuilder
    private var resultScreen: some View {
        VStack(spacing: 18) {
            switch model.phase {
            case .starting, .capturing:
                ProgressView("Camera starten")
            case .captured:
                Image(systemName: "checkmark.circle").font(.system(size: 54)).foregroundStyle(.teal)
                Text("Alle foto's zijn opgeslagen").font(.title3.bold())
                Text("Het model op de iPhone heeft beperkt detail. Gebruik een precisiescan voor het fijnste resultaat.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                Button("Maak model") { model.build() }.buttonStyle(.borderedProminent)
            case .building:
                ProgressView(value: model.progress) { Text("Model berekenen") }
                Text(model.progress.formatted(.percent.precision(.fractionLength(0))))
                    .monospacedDigit()
                Text("Laat de app open staan").font(.footnote).foregroundStyle(.secondary)
            case .done:
                Image(systemName: "cube").font(.system(size: 54)).foregroundStyle(.teal)
                Text("Je model is klaar").font(.title3.bold())
                Button("Bekijk model") { preview = model.project.model }.buttonStyle(.borderedProminent)
            case .failed:
                Image(systemName: "exclamationmark.triangle").font(.system(size: 54)).foregroundStyle(.orange)
                Text("De scan is niet gelukt").font(.title3.bold())
                Text(model.message).multilineTextAlignment(.center).foregroundStyle(.secondary)
            }
        }
        .padding(28)
    }
}

struct CaptureScreen: View {
    let session: ObjectCaptureSession
    @State private var confirmFinish = false

    private static let hints: [String: String] = [
        "environmentLowLight": "Meer licht nodig",
        "environmentTooDark": "Het is te donker",
        "movingTooFast": "Beweeg langzamer",
        "objectTooClose": "Ga verder weg",
        "objectTooFar": "Kom dichterbij",
        "outOfFieldOfView": "Richt op het object",
        "objectNotDetected": "Object niet gevonden",
        "objectNotFlippable": "Dit object kun je beter niet omdraaien",
        "overCapturing": "Genoeg voor de iPhone, extra foto's zijn voor de pc"
    ]

    private var hint: String? {
        session.feedback.compactMap { Self.hints[String(describing: $0)] }.sorted().first
    }

    var body: some View {
        ObjectCaptureView(session: session)
            .ignoresSafeArea()
            .overlay(alignment: .bottom) {
                VStack(spacing: 12) {
                    if let hint {
                        Text(hint)
                            .font(.subheadline.weight(.medium))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(.black.opacity(0.7), in: Capsule())
                    }
                    controls
                }
                .padding()
            }
            .confirmationDialog("Scan afronden?", isPresented: $confirmFinish, titleVisibility: .visible) {
                Button("Afronden") { session.finish() }
            }
    }

    @ViewBuilder
    private var controls: some View {
        switch session.state {
        case .ready:
            Button("Zoek object") { _ = session.startDetecting() }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
        case .detecting:
            HStack {
                Button("Opnieuw") { _ = session.resetDetection() }.buttonStyle(.bordered)
                Button("Start scan") { session.startCapturing() }.buttonStyle(.borderedProminent)
            }
            .controlSize(.large)
        case .capturing:
            VStack(spacing: 10) {
                Text(session.userCompletedScanPass ? "Ronde compleet, \(session.numberOfShotsTaken) foto's" : "\(session.numberOfShotsTaken) foto's")
                    .font(.headline.monospacedDigit())
                HStack {
                    Button("Andere hoogte") { session.beginNewScanPass() }.buttonStyle(.bordered)
                    Button("Omgedraaid") { session.beginNewScanPassAfterFlip() }.buttonStyle(.bordered)
                    Button("Klaar") { confirmFinish = true }.buttonStyle(.borderedProminent)
                }
            }
        case .finishing:
            ProgressView("Foto's opslaan")
        default:
            ProgressView()
        }
    }
}
