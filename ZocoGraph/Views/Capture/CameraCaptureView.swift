import SwiftUI
import PhotosUI
@preconcurrency import AVFoundation

/// Capa de vista previa de cámara nativa (`AVCaptureVideoPreviewLayer`) sin lógica de negocio.
private struct CameraPreviewLayerView: UIViewRepresentable {
    let session: AVCaptureSession
    let onTapFocus: (CGPoint) -> Void

    final class PreviewContainerView: UIView {
        override class var layerClass: AnyClass {
            AVCaptureVideoPreviewLayer.self
        }

        var previewLayer: AVCaptureVideoPreviewLayer? {
            layer as? AVCaptureVideoPreviewLayer
        }
    }

    @MainActor
    final class Coordinator: NSObject {
        let onTapFocus: (CGPoint) -> Void
        weak var containerView: PreviewContainerView?

        init(onTapFocus: @escaping (CGPoint) -> Void) {
            self.onTapFocus = onTapFocus
        }

        @objc func handleTap(_ recognizer: UITapGestureRecognizer) {
            guard let view = containerView,
                  let previewLayer = view.previewLayer else { return }
            let location = recognizer.location(in: view)
            // Conversión de coordenadas UIKit (origen superior-izquierdo) → sensor de cámara AVFoundation.
            let devicePoint = previewLayer.captureDevicePointConverted(fromLayerPoint: location)
            onTapFocus(devicePoint)
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onTapFocus: onTapFocus)
    }

    func makeUIView(context: Context) -> PreviewContainerView {
        let view = PreviewContainerView()
        view.backgroundColor = .black
        if let previewLayer = view.previewLayer {
            previewLayer.session = session
            previewLayer.videoGravity = .resizeAspectFill
        }
        context.coordinator.containerView = view
        let tap = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleTap(_:))
        )
        view.addGestureRecognizer(tap)
        return view
    }

    func updateUIView(_ uiView: PreviewContainerView, context: Context) {
        if uiView.previewLayer?.session !== session {
            uiView.previewLayer?.session = session
        }
    }
}

/// Pantalla de Captura e Importación del Estudio Fotográfico.
public struct CameraCaptureView: View {
    @Bindable public var viewModel: CaptureViewModel
    public let onImageSelected: (Data) -> Void

    @State private var selectedPickerItem: PhotosPickerItem?

    public init(
        viewModel: CaptureViewModel,
        onImageSelected: @escaping (Data) -> Void
    ) {
        self.viewModel = viewModel
        self.onImageSelected = onImageSelected
    }

    public var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            cameraStage

            VStack(spacing: 0) {
                topToolbar
                Spacer()
                bottomControls
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)

            if viewModel.isCapturing || viewModel.isImporting {
                Color.black.opacity(0.45)
                    .ignoresSafeArea()
                    .overlay {
                        ProgressView(viewModel.isCapturing ? "Capturando..." : "Importando...")
                            .tint(.white)
                            .foregroundStyle(.white)
                            .padding(20)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
                    }
            }
        }
        .task {
            await viewModel.onAppear()
        }
        .onDisappear {
            viewModel.onDisappear()
        }
        .onChange(of: selectedPickerItem) { _, newItem in
            guard let newItem else { return }
            Task {
                await viewModel.importPhoto(from: newItem) { data in
                    onImageSelected(data)
                }
                selectedPickerItem = nil
            }
        }
        .alert(
            "Aviso de Captura",
            isPresented: Binding(
                get: { viewModel.activeError != nil },
                set: { if !$0 { viewModel.dismissError() } }
            ),
            presenting: viewModel.activeError
        ) { _ in
            Button("Entendido", role: .cancel) {
                viewModel.dismissError()
            }
        } message: { error in
            Text(error.localizedDescription)
        }
    }

    @ViewBuilder
    private var cameraStage: some View {
        switch viewModel.cameraState {
        case .ready:
            ZStack {
                CameraPreviewLayerView(session: viewModel.captureSession) { devicePoint in
                    viewModel.focus(at: devicePoint)
                }
                .ignoresSafeArea()

                GridLevelOverlay(
                    showGrid: viewModel.showGrid,
                    showLeveler: viewModel.showLeveler,
                    reading: viewModel.levelReading
                )
                .ignoresSafeArea()
            }

        case .idle:
            VStack(spacing: 12) {
                ProgressView()
                    .tint(.white)
                Text("Iniciando cámara de estudio...")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.8))
            }

        case .permissionDenied:
            unavailableCard(
                icon: "camera.fill",
                title: "Permiso de Cámara Requerido",
                subtitle: "Habilita el acceso a la cámara en Ajustes o importa un producto desde tu fototeca.",
                showSettingsButton: true
            )

        case .unavailable:
            unavailableCard(
                icon: "photo.on.rectangle.angled",
                title: "Estudio ZocoGraph",
                subtitle: "La cámara no está disponible en este dispositivo. Selecciona una foto de producto desde tu fototeca para comenzar.",
                showSettingsButton: false
            )

        case .failed(let message):
            unavailableCard(
                icon: "exclamationmark.triangle.fill",
                title: "Cámara no disponible",
                subtitle: message,
                showSettingsButton: false
            )
        }
    }

    private func unavailableCard(
        icon: String,
        title: String,
        subtitle: String,
        showSettingsButton: Bool
    ) -> some View {
        VStack(spacing: 16) {
            Image(systemName: icon)
                .font(.system(size: 44))
                .foregroundStyle(.white)

            Text(title)
                .font(.title3.weight(.semibold))
                .foregroundStyle(.white)

            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.75))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)

            HStack(spacing: 12) {
                if showSettingsButton, let settingsURL = URL(string: UIApplication.openSettingsURLString) {
                    Link(destination: settingsURL) {
                        Label("Abrir Ajustes", systemImage: "gear")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(.white.opacity(0.18), in: Capsule())
                            .foregroundStyle(.white)
                    }
                }

                PhotosPicker(selection: $selectedPickerItem, matching: .images) {
                    Label("Importar Foto", systemImage: "photo.stack")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 18)
                        .padding(.vertical, 10)
                        .background(Color.white, in: Capsule())
                        .foregroundStyle(.black)
                }
            }
            .padding(.top, 4)
        }
        .padding(24)
    }

    private var topToolbar: some View {
        HStack {
            Text("ZocoGraph")
                .font(.headline.weight(.bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(.black.opacity(0.45), in: Capsule())

            Spacer()

            HStack(spacing: 12) {
                if viewModel.cameraState == .ready {
                    Button {
                        viewModel.cycleFlashMode()
                    } label: {
                        Image(systemName: viewModel.flashMode.iconName)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 38, height: 38)
                            .background(.black.opacity(0.45), in: Circle())
                    }
                    .accessibilityLabel("Cambiar modo de flash")

                    Button {
                        viewModel.showGrid.toggle()
                    } label: {
                        Image(systemName: "grid")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(viewModel.showGrid ? .yellow : .white)
                            .frame(width: 38, height: 38)
                            .background(.black.opacity(0.45), in: Circle())
                    }
                    .accessibilityLabel("Mostrar retícula")

                    Button {
                        viewModel.showLeveler.toggle()
                    } label: {
                        Image(systemName: "level")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(viewModel.showLeveler ? .yellow : .white)
                            .frame(width: 38, height: 38)
                            .background(.black.opacity(0.45), in: Circle())
                    }
                    .accessibilityLabel("Mostrar nivelador")
                }
            }
        }
    }

    private var bottomControls: some View {
        HStack(alignment: .center) {
            // Botón de importación desde Fototeca (PhotosPicker)
            PhotosPicker(selection: $selectedPickerItem, matching: .images) {
                VStack(spacing: 4) {
                    Image(systemName: "photo.on.rectangle")
                        .font(.system(size: 22, weight: .medium))
                    Text("Galería")
                        .font(.caption2.weight(.medium))
                }
                .foregroundStyle(.white)
                .frame(width: 64, height: 64)
                .background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 16))
            }

            Spacer()

            // Botón de disparo de cámara
            Button {
                Task {
                    await viewModel.capturePhoto { data in
                        onImageSelected(data)
                    }
                }
            } label: {
                ZStack {
                    Circle()
                        .stroke(Color.white, lineWidth: 4)
                        .frame(width: 76, height: 76)
                    Circle()
                        .fill(viewModel.cameraState == .ready ? Color.white : Color.white.opacity(0.35))
                        .frame(width: 62, height: 62)
                }
            }
            .disabled(viewModel.cameraState != .ready || viewModel.isCapturing)
            .accessibilityLabel("Tomar foto de producto")

            Spacer()

            // Indicador 100% On-Device
            VStack(spacing: 4) {
                Image(systemName: "cpu")
                    .font(.system(size: 18, weight: .medium))
                Text("On-Device")
                    .font(.caption2.weight(.medium))
            }
            .foregroundStyle(.white.opacity(0.75))
            .frame(width: 64, height: 64)
            .background(.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 16))
        }
        .padding(.bottom, 12)
    }
}
