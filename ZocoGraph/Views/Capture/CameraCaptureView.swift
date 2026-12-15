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
            StudioTheme.background.ignoresSafeArea()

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
            GridLevelOverlay(
                showGrid: viewModel.showGrid,
                showLeveler: viewModel.showLeveler,
                reading: viewModel.levelReading
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                CameraPreviewLayerView(session: viewModel.captureSession) { devicePoint in
                    viewModel.focus(at: devicePoint)
                }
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
        VStack(spacing: 14) {
            Image(systemName: icon)
                .font(.largeTitle)
                .foregroundStyle(StudioTheme.textSecondary)

            Text(title)
                .font(.title3.weight(.bold))
                .foregroundStyle(StudioTheme.textPrimary)

            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(StudioTheme.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 12)

            HStack(spacing: 12) {
                if showSettingsButton, let settingsURL = URL(string: UIApplication.openSettingsURLString) {
                    Link(destination: settingsURL) {
                        Label("Abrir Ajustes", systemImage: "gear")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 16)
                            .frame(minHeight: 44)
                            .background(StudioTheme.elevatedSurface, in: Capsule())
                            .overlay {
                                Capsule().stroke(StudioTheme.border, lineWidth: 1)
                            }
                            .foregroundStyle(StudioTheme.textPrimary)
                    }
                }

                PhotosPicker(selection: $selectedPickerItem, matching: .images) {
                    Label("Importar Foto", systemImage: "photo.stack")
                        .font(.subheadline.weight(.bold))
                        .padding(.horizontal, 20)
                        .frame(minHeight: 44)
                        .background(StudioTheme.accent, in: Capsule())
                        .foregroundStyle(StudioTheme.onAccent)
                }
            }
            .padding(.top, 4)
        }
        .padding(24)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(StudioTheme.surface)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(StudioTheme.border, lineWidth: 1)
        }
        .padding(.horizontal, 24)
    }

    private var topToolbar: some View {
        HStack {
            HStack(spacing: 8) {
                Image("ZocoLogo")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 24, height: 24)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                Text("ZocoGraph")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(StudioTheme.textPrimary)

                ZocoDemoBadge(compact: true)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(StudioTheme.surface.opacity(0.92), in: Capsule())
            .overlay {
                Capsule().stroke(StudioTheme.border, lineWidth: 1)
            }

            Spacer()

            HStack(spacing: 10) {
                if viewModel.cameraState == .ready {
                    Button {
                        StudioHaptics.selection()
                        viewModel.cycleFlashMode()
                    } label: {
                        Image(systemName: viewModel.flashMode.iconName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(viewModel.flashMode == .off ? StudioTheme.textPrimary : StudioTheme.accent)
                            .frame(width: 44, height: 44)
                            .background(StudioTheme.surface.opacity(0.92), in: Circle())
                            .overlay {
                                Circle().stroke(StudioTheme.border, lineWidth: 1)
                            }
                    }
                    .accessibilityLabel("Cambiar modo de flash")

                    Button {
                        StudioHaptics.selection()
                        viewModel.showGrid.toggle()
                    } label: {
                        Image(systemName: "grid")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(viewModel.showGrid ? StudioTheme.accent : StudioTheme.textPrimary)
                            .frame(width: 44, height: 44)
                            .background(StudioTheme.surface.opacity(0.92), in: Circle())
                            .overlay {
                                Circle().stroke(StudioTheme.border, lineWidth: 1)
                            }
                    }
                    .accessibilityLabel("Mostrar retícula")

                    Button {
                        StudioHaptics.selection()
                        viewModel.showLeveler.toggle()
                    } label: {
                        Image(systemName: "level")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(viewModel.showLeveler ? StudioTheme.accent : StudioTheme.textPrimary)
                            .frame(width: 44, height: 44)
                            .background(StudioTheme.surface.opacity(0.92), in: Circle())
                            .overlay {
                                Circle().stroke(StudioTheme.border, lineWidth: 1)
                            }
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
                        .font(.title3.weight(.medium))
                        .foregroundStyle(StudioTheme.accent)
                    Text("Galería")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(StudioTheme.textPrimary)
                }
                .frame(width: 68, height: 64)
                .background(StudioTheme.surface.opacity(0.92), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(StudioTheme.border, lineWidth: 1)
                }
            }

            Spacer()

            // Botón de disparo de cámara con aro lima Zoco
            Button {
                StudioHaptics.mediumImpact()
                Task {
                    await viewModel.capturePhoto { data in
                        onImageSelected(data)
                    }
                }
            } label: {
                ZStack {
                    Circle()
                        .stroke(
                            viewModel.cameraState == .ready ? StudioTheme.accent : StudioTheme.border,
                            lineWidth: 3.5
                        )
                        .frame(width: 78, height: 78)
                    Circle()
                        .fill(viewModel.cameraState == .ready ? StudioTheme.textPrimary : StudioTheme.textMuted.opacity(0.35))
                        .frame(width: 62, height: 62)
                }
            }
            .disabled(viewModel.cameraState != .ready || viewModel.isCapturing)
            .accessibilityLabel("Tomar foto de producto")

            Spacer()

            // Indicador 100% Local
            VStack(spacing: 4) {
                Image(systemName: "lock.shield")
                    .font(.body.weight(.medium))
                    .foregroundStyle(StudioTheme.textSecondary)
                Text("Offline")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(StudioTheme.textSecondary)
            }
            .frame(width: 68, height: 64)
            .background(StudioTheme.surface.opacity(0.82), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(StudioTheme.border, lineWidth: 1)
            }
        }
        .padding(.bottom, 12)
    }
}
