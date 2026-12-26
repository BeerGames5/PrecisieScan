import ARKit
import SceneKit
import SwiftUI

struct LidarPreview: UIViewRepresentable {
    let session: ARSession

    func makeUIView(context: Context) -> ARSCNView {
        let view = ARSCNView()
        view.session = session
        return view
    }

    func updateUIView(_ view: ARSCNView, context: Context) {}
}

struct LidarView: View {
    @StateObject private var recorder: LidarRecorder
    @Environment(\.dismiss) private var dismiss

    init(project: ScanProject) {
        _recorder = StateObject(wrappedValue: LidarRecorder(project: project))
    }

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Button("Klaar") { dismiss() }
                    .disabled(recorder.recording || recorder.saving)
                Spacer()
                Text("LiDAR en sensoren").font(.headline)
                Spacer()
                if recorder.saving { ProgressView() } else { Color.clear.frame(width: 44, height: 1) }
            }
            .padding(.horizontal)
            LidarPreview(session: recorder.session)
                .overlay(alignment: .top) {
                    Text(recorder.status)
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(.black.opacity(0.7), in: Capsule())
                        .padding(10)
                }
            if recorder.recording || recorder.saving || recorder.finished {
                HStack(spacing: 24) {
                    LabeledContent("Punten", value: recorder.points.formatted())
                    LabeledContent("Beelden", value: recorder.frames.formatted())
                }
                .font(.footnote.monospacedDigit())
                .padding(.horizontal)
            } else {
                VStack(spacing: 8) {
                    Stepper("Puntafstand \(Int(recorder.voxelMillimeters)) mm", value: $recorder.voxelMillimeters, in: 2...20, step: 1)
                    Stepper("Bereik \(recorder.maximumDistance, specifier: "%.1f") m", value: $recorder.maximumDistance, in: 0.5...5, step: 0.5)
                    Toggle("Foto's en dieptebeelden bewaren", isOn: $recorder.saveFrames)
                }
                .font(.subheadline)
                .padding(.horizontal)
            }
            if !recorder.finished {
                Button(recorder.recording ? "Stop en bewaar" : "Start opname") {
                    if recorder.recording { recorder.stop() } else { recorder.start() }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .tint(recorder.recording ? .red : .teal)
                .disabled(recorder.saving)
                .padding(.bottom, 8)
            }
        }
        .tint(.teal)
        .background(.black)
        .onAppear { recorder.open() }
        .onDisappear { recorder.close() }
    }
}
