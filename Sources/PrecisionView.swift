import AVFoundation
import SwiftUI
import UIKit

final class PreviewUIView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

    var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    var onTap: ((CGPoint) -> Void)?

    @objc func tapped(_ gesture: UITapGestureRecognizer) {
        onTap?(previewLayer.captureDevicePointConverted(fromLayerPoint: gesture.location(in: self)))
    }
}

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    let onTap: (CGPoint) -> Void

    func makeUIView(context: Context) -> PreviewUIView {
        let view = PreviewUIView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspect
        view.onTap = onTap
        view.addGestureRecognizer(UITapGestureRecognizer(target: view, action: #selector(PreviewUIView.tapped(_:))))
        return view
    }

    func updateUIView(_ view: PreviewUIView, context: Context) {
        view.onTap = onTap
    }
}

struct CoverageRing: View {
    let count: Int
    let filled: Set<Int>
    let current: Int?

    var body: some View {
        Canvas { context, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = min(size.width, size.height) / 2 - 8
            let step = 360.0 / Double(count)
            for index in 0..<count {
                var path = Path()
                path.addArc(
                    center: center,
                    radius: radius,
                    startAngle: .degrees(Double(index) * step + step * 0.12),
                    endAngle: .degrees(Double(index + 1) * step - step * 0.12),
                    clockwise: false
                )
                let color: Color = index == current ? .white : (filled.contains(index) ? .teal : .white.opacity(0.2))
                context.stroke(path, with: .color(color), lineWidth: index == current ? 13 : 8)
            }
        }
    }
}

struct PrecisionView: View {
    @StateObject private var camera: PrecisionCamera
    @Environment(\.dismiss) private var dismiss
    @State private var showSettings = false
    @State private var measureStart: Date?

    init(project: ScanProject) {
        _camera = StateObject(wrappedValue: PrecisionCamera(project: project))
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Button("Klaar") { dismiss() }
                    .disabled(camera.busy)
                Spacer()
                Text("Ronde \(camera.round)").font(.headline)
                Spacer()
                Button {
                    showSettings = true
                } label: {
                    Image(systemName: "slider.horizontal.3").font(.title3)
                }
                .accessibilityLabel("Instellingen")
                .disabled(camera.running || camera.busy)
            }
            .padding(.horizontal)
            CameraPreview(session: camera.session) { camera.focus(at: $0) }
                .overlay(alignment: .top) {
                    Text(camera.status)
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(.black.opacity(0.7), in: Capsule())
                        .padding(10)
                }
            HStack(spacing: 18) {
                ZStack {
                    CoverageRing(count: camera.segmentCount, filled: camera.filled, current: camera.currentSegment)
                    VStack(spacing: 0) {
                        Text("\(camera.filled.count)").font(.title2.monospacedDigit().bold())
                        Text("van \(camera.segmentCount)").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .frame(width: 124, height: 124)
                VStack(alignment: .leading, spacing: 6) {
                    Label(camera.still ? "Stil genoeg" : "Houd stil", systemImage: camera.still ? "checkmark.circle.fill" : "hand.raised.fill")
                        .foregroundStyle(camera.still ? .green : .orange)
                    Text("Onscherpte \(camera.blur, specifier: "%.1f") px")
                    Text("Kijkhoek \(camera.elevation, specifier: "%.0f")°")
                    Text("Totaal \(camera.totalPhotos), afgekeurd \(camera.rejectedPhotos)")
                    if camera.megapixels > 0 {
                        Text("Laatste foto \(camera.megapixels, specifier: "%.0f") MP")
                    }
                }
                .font(.footnote.monospacedDigit())
                Spacer(minLength: 0)
            }
            .padding(.horizontal)
            HStack(spacing: 12) {
                if camera.running {
                    Button("Pauze") { camera.pause() }.buttonStyle(.bordered)
                } else if camera.completed {
                    Button("Volgende ronde") { camera.nextRound() }.buttonStyle(.borderedProminent)
                } else {
                    Button(camera.roundPhotos > 0 ? "Hervat" : "Start ronde") { camera.startRound() }
                        .buttonStyle(.borderedProminent)
                        .disabled(!camera.ready || camera.busy)
                    if camera.roundPhotos > 0 {
                        Button("Nieuwe ronde") { camera.nextRound() }
                            .buttonStyle(.bordered)
                            .disabled(camera.busy)
                    }
                }
                Button("Extra foto", systemImage: "camera") { camera.captureManually() }
                    .buttonStyle(.bordered)
                    .disabled(!camera.ready || camera.busy)
            }
            .controlSize(.large)
            .padding(.bottom, 8)
        }
        .tint(.teal)
        .background(.black)
        .onAppear { camera.open() }
        .onDisappear { camera.close() }
        .sheet(isPresented: $showSettings) { settings }
    }

    private var settings: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Lens", selection: Binding(get: { camera.lens }, set: { camera.select($0) })) {
                        ForEach(LensChoice.allCases) { Text($0.rawValue).tag($0) }
                    }
                } footer: {
                    Text("Gebruik 1x als standaard. Kies macro alleen voor kleine details van heel dichtbij.")
                }
                Section {
                    Picker("Methode", selection: $camera.trigger) {
                        ForEach(TriggerMode.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .disabled(camera.roundPhotos > 0)
                    if camera.trigger == .turntable {
                        Toggle("Plateau blijft draaien", isOn: $camera.continuousTurn)
                            .disabled(camera.roundPhotos > 0)
                        if camera.continuousTurn {
                            Stepper("Eén omwenteling \(Int(camera.secondsPerTurn)) s", value: $camera.secondsPerTurn, in: 15...900, step: 1)
                                .disabled(camera.roundPhotos > 0)
                            Button(measureStart == nil ? "Meet omwenteling" : "Stop na één omwenteling") {
                                if let start = measureStart {
                                    camera.secondsPerTurn = min(900, max(15, Date().timeIntervalSince(start).rounded()))
                                    measureStart = nil
                                } else {
                                    measureStart = Date()
                                }
                            }
                            .disabled(camera.roundPhotos > 0)
                        } else {
                            Stepper("Elke \(Int(camera.interval)) seconden", value: $camera.interval, in: 2...20, step: 1)
                        }
                    }
                } footer: {
                    if camera.trigger == .turntable && camera.continuousTurn {
                        Text("Een foto elke \(camera.secondsPerTurn / Double(camera.segmentCount), specifier: "%.1f") s. Gemiste foto's maakt de app in de volgende omwenteling. Zet de iPhone op een statief voor een egale achtergrond.")
                    } else {
                        Text("Bij een draaiplateau staat de iPhone op een statief voor een egale achtergrond.")
                    }
                }
                Section {
                    Picker("Foto's per ronde", selection: $camera.segmentCount) {
                        Text("36 snel").tag(36)
                        Text("72 fijn").tag(72)
                        Text("120 ultra").tag(120)
                    }
                    .disabled(camera.roundPhotos > 0)
                    Picker("Stilstand", selection: $camera.stillness) {
                        ForEach(StillnessLevel.allCases) { Text($0.rawValue).tag($0) }
                    }
                } footer: {
                    Text("Lukt stilhouden niet bij streng? Zet meer lamplicht op het object of kies normaal.")
                }
            }
            .navigationTitle("Instellingen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Gereed") { showSettings = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
