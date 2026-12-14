import SwiftUI

/// Pantalla principal del Estudio Interactivo en Tiempo Real (60 FPS, Zero-Copy en GPU).
public struct StudioEditorView: View {
    @Bindable public var viewModel: StudioViewModel
    public let onClose: () -> Void

    @State private var showExportSheet = false
    @State private var lastDragTranslation: CGSize = .zero

    public init(viewModel: StudioViewModel, onClose: @escaping () -> Void) {
        self.viewModel = viewModel
        self.onClose = onClose
    }

    public var body: some View {
        VStack(spacing: 0) {
            topBar

            canvasArea
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            inspectorTabs

            activeControlPanel
                .frame(height: 235)
                .background(Color(white: 0.10))
        }
        .background(Color(white: 0.06).ignoresSafeArea())
        .sheet(isPresented: $showExportSheet) {
            ExportSheetView(viewModel: viewModel)
                .presentationDetents([.medium, .large])
        }
        .alert(
            "Error en el Estudio",
            isPresented: Binding(
                get: { viewModel.activeError != nil },
                set: { if !$0 { viewModel.dismissError() } }
            ),
            presenting: viewModel.activeError
        ) { _ in
            Button("Volver a Captura", role: .cancel) {
                viewModel.dismissError()
                if viewModel.sessionInfo == nil {
                    onClose()
                }
            }
        } message: { error in
            Text(error.localizedDescription)
        }
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            Button(action: onClose) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(Color.white.opacity(0.10), in: Circle())
            }
            .accessibilityLabel("Volver a la cámara")

            Spacer()

            // Botón mantener presionado para comparar con la foto original
            Image(systemName: "rectangle.on.rectangle")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(viewModel.isComparingOriginal ? .yellow : .white)
                .frame(width: 36, height: 36)
                .background(Color.white.opacity(0.10), in: Circle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { _ in
                            if !viewModel.isComparingOriginal {
                                viewModel.isComparingOriginal = true
                            }
                        }
                        .onEnded { _ in
                            viewModel.isComparingOriginal = false
                        }
                )
                .accessibilityLabel("Mantener para comparar original")

            Button {
                viewModel.resetAllParameters()
            } label: {
                Image(systemName: "arrow.counterclockwise")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(Color.white.opacity(0.10), in: Circle())
            }
            .accessibilityLabel("Restablecer ajustes")

            Button {
                showExportSheet = true
            } label: {
                Text("Exportar")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(Color.white, in: Capsule())
            }
            .disabled(viewModel.isSegmenting || viewModel.sessionInfo == nil)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var canvasArea: some View {
        GeometryReader { geometry in
            let ratio = viewModel.parameters.framing.aspectRatio.ratio
            let fittedSize = aspectFittedSize(in: geometry.size, ratio: ratio)

            ZStack {
                if viewModel.isSegmenting {
                    VStack(spacing: 14) {
                        ProgressView()
                            .controlSize(.large)
                            .tint(.white)
                        Text("Segmentando producto en Neural Engine...")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.white.opacity(0.85))
                    }
                } else {
                    ZStack {
                        if viewModel.parameters.background.isTransparent {
                            CheckerboardPattern(squareSize: 12)
                        }

                        MetalPreviewView(
                            ciImage: viewModel.previewCIImage,
                            metalProvider: viewModel.metalProvider
                        )
                    }
                    .frame(width: fittedSize.width, height: fittedSize.height)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(Color.white.opacity(0.14), lineWidth: 1)
                    }
                    .shadow(color: .black.opacity(0.45), radius: 18, y: 8)
                    .gesture(
                        DragGesture()
                            .onChanged { value in
                                let dx = (value.translation.width - lastDragTranslation.width) / max(fittedSize.width, 1)
                                let dy = (value.translation.height - lastDragTranslation.height) / max(fittedSize.height, 1)
                                lastDragTranslation = value.translation
                                viewModel.applyNormalizedDrag(deltaX: Double(dx), deltaY: Double(dy))
                            }
                            .onEnded { _ in
                                lastDragTranslation = .zero
                            }
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(16)
    }

    private var inspectorTabs: some View {
        HStack(spacing: 0) {
            ForEach(StudioToolTab.allCases) { tab in
                let isSelected = (viewModel.selectedTab == tab)
                Button {
                    viewModel.selectedTab = tab
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: tab.iconName)
                            .font(.system(size: 16, weight: .semibold))
                        Text(tab.title)
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(isSelected ? .white : .white.opacity(0.5))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(isSelected ? Color.white.opacity(0.10) : Color.clear)
                }
                .buttonStyle(.plain)
            }
        }
        .background(Color(white: 0.12))
    }

    @ViewBuilder
    private var activeControlPanel: some View {
        switch viewModel.selectedTab {
        case .background:
            BackgroundControlsView(style: $viewModel.parameters.background)
        case .shadows:
            ShadowControlsView(
                contactShadow: $viewModel.parameters.contactShadow,
                castShadow: $viewModel.parameters.castShadow
            )
        case .lighting:
            LightingControlsView(
                lighting: $viewModel.parameters.lighting,
                maskErosionRadius: $viewModel.parameters.maskErosionRadius
            )
        case .framing:
            FramingControlsView(
                framing: $viewModel.parameters.framing,
                onResetFraming: { viewModel.resetFraming() }
            )
        }
    }

    private func aspectFittedSize(in container: CGSize, ratio: CGFloat) -> CGSize {
        let maxW = max(container.width, 1)
        let maxH = max(container.height, 1)
        if maxW / maxH > ratio {
            return CGSize(width: maxH * ratio, height: maxH)
        } else {
            return CGSize(width: maxW, height: maxW / ratio)
        }
    }
}
