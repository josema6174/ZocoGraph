import SwiftUI

/// Pantalla principal del Estudio Interactivo (60 FPS, Zero-Copy en GPU).
///
/// Diseño Zero-Scroll Bottom Deck estilo Apple / Square Photo Studio:
/// - Barra superior minimalista (`<`, Antes/Después, Deshacer, `Exportar`).
/// - Lienzo central fijo con gestos directos (arrastrar con guías magnéticas,
///   pellizcar para escalar y mantener presionado para comparar con la foto original).
/// - Panel inferior de altura fija sin scroll vertical con 4 pestañas de una mano.
public struct StudioEditorView: View {
    @Bindable public var viewModel: StudioViewModel
    public let onClose: () -> Void

    @State private var showExportSheet = false

    // Estado gestual local del lienzo (no modifica el motor ni el ViewModel)
    @State private var isDraggingProduct = false
    @State private var dragStartOffset: CGPoint?
    @State private var isSnappedCenterX = false
    @State private var isSnappedCenterY = false
    @State private var pinchStartScale: Double?
    @State private var isHoldingCanvasCompare = false

    private let magneticSnapThreshold: Double = 0.025

    public init(viewModel: StudioViewModel, onClose: @escaping () -> Void) {
        self.viewModel = viewModel
        self.onClose = onClose
    }

    public var body: some View {
        VStack(spacing: 0) {
            topBar

            canvasArea
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            bottomDeck
        }
        .background(StudioTheme.background.ignoresSafeArea())
        .onChange(of: viewModel.parameters.background) { _, newBackground in
            // Adaptador silencioso: armoniza el Light Wrap al cambiar de fondo sin controles técnicos.
            if newBackground.isTransparent {
                viewModel.parameters.lighting.lightWrapIntensity = 0.0
            } else {
                let bgLuma = newBackground.dominantColor.perceivedLuminance
                let exposureFactor = min(max((viewModel.parameters.lighting.exposure + 1.15) / 2.30, 0.0), 1.0)
                viewModel.parameters.lighting.lightWrapIntensity = min(
                    max(0.012 + bgLuma * 0.012 + exposureFactor * 0.004, 0.010),
                    0.030
                )
            }
        }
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

    // MARK: - Barra Superior Minimalista

    private var topBar: some View {
        HStack(spacing: 10) {
            Button {
                StudioHaptics.selection()
                onClose()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(StudioTheme.textPrimary)
                    .frame(width: 44, height: 44)
                    .background(StudioTheme.surface, in: Circle())
                    .overlay {
                        Circle().stroke(StudioTheme.border, lineWidth: 1)
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Atrás")

            Spacer()

            // Botón mantener presionado para comparar Antes / Después
            Image(systemName: "rectangle.on.rectangle")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(viewModel.isComparingOriginal ? StudioTheme.onAccent : StudioTheme.textPrimary)
                .frame(width: 44, height: 44)
                .background(
                    Circle().fill(viewModel.isComparingOriginal ? StudioTheme.accent : StudioTheme.surface)
                )
                .overlay {
                    Circle().stroke(
                        viewModel.isComparingOriginal ? Color.clear : StudioTheme.border,
                        lineWidth: 1
                    )
                }
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { _ in
                            if !viewModel.isComparingOriginal {
                                StudioHaptics.lightImpact()
                                viewModel.isComparingOriginal = true
                            }
                        }
                        .onEnded { _ in
                            viewModel.isComparingOriginal = false
                        }
                )
                .accessibilityLabel("Comparar antes y después")

            Button {
                StudioHaptics.mediumImpact()
                viewModel.resetAllParameters()
            } label: {
                Image(systemName: "arrow.counterclockwise")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(StudioTheme.textPrimary)
                    .frame(width: 44, height: 44)
                    .background(StudioTheme.surface, in: Circle())
                    .overlay {
                        Circle().stroke(StudioTheme.border, lineWidth: 1)
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Deshacer cambios")

            Button {
                StudioHaptics.selection()
                showExportSheet = true
            } label: {
                Text("Exportar")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(StudioTheme.onAccent)
                    .padding(.horizontal, 18)
                    .frame(minHeight: 44)
                    .background(StudioTheme.accent, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(viewModel.isSegmenting || viewModel.sessionInfo == nil)
            .opacity((viewModel.isSegmenting || viewModel.sessionInfo == nil) ? 0.45 : 1.0)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 10)
    }

    // MARK: - Lienzo Central Fijo (Drag Magnético + Pinch + Long-Press Comparar)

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
                        Text("Preparando tu producto...")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(StudioTheme.textSecondary)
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

                        // Guías magnéticas sutiles al centrar el producto
                        if isDraggingProduct {
                            magneticCenterGuides
                        }

                        // Etiqueta discreta al comparar original o al añadir/quitar un objeto por toque
                        if viewModel.isComparingOriginal {
                            canvasStatusBadge("Original")
                        } else if let feedback = viewModel.instanceSelectionFeedback {
                            canvasStatusBadge(feedback)
                        }
                    }
                    .frame(width: fittedSize.width, height: fittedSize.height)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(StudioTheme.border, lineWidth: 1)
                    }
                    .shadow(color: .black.opacity(0.55), radius: 22, y: 10)
                    .contentShape(Rectangle())
                    .gesture(productDragGesture(canvasSize: fittedSize))
                    .simultaneousGesture(productPinchGesture)
                    .simultaneousGesture(canvasCompareGesture)
                    .simultaneousGesture(productTapToggleGesture(canvasSize: fittedSize))
                    .animation(.easeInOut(duration: 0.16), value: viewModel.isComparingOriginal)
                    .animation(.easeInOut(duration: 0.16), value: viewModel.instanceSelectionFeedback)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func canvasStatusBadge(_ title: String) -> some View {
        VStack {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(.black.opacity(0.68), in: Capsule())
                .overlay {
                    Capsule().stroke(StudioTheme.border, lineWidth: 1)
                }
                .padding(.top, 12)
            Spacer()
        }
        .allowsHitTesting(false)
        .transition(.opacity)
    }

    private func productTapToggleGesture(canvasSize: CGSize) -> some Gesture {
        SpatialTapGesture()
            .onEnded { value in
                guard viewModel.hasSecondaryInstances,
                      !isDraggingProduct,
                      !isHoldingCanvasCompare,
                      pinchStartScale == nil else {
                    return
                }
                let normalized = CGPoint(
                    x: min(max(value.location.x / max(canvasSize.width, 1), 0), 1),
                    y: min(max(value.location.y / max(canvasSize.height, 1), 0), 1)
                )
                Task {
                    let changed = await viewModel.handleCanvasTap(normalizedSwiftUIPoint: normalized)
                    if changed {
                        StudioHaptics.selection()
                    }
                }
            }
    }

    private var magneticCenterGuides: some View {
        ZStack {
            if isSnappedCenterX {
                Rectangle()
                    .fill(StudioTheme.accent.opacity(0.85))
                    .frame(width: 1.2)
                    .frame(maxHeight: .infinity)
            }
            if isSnappedCenterY {
                Rectangle()
                    .fill(StudioTheme.accent.opacity(0.85))
                    .frame(height: 1.2)
                    .frame(maxWidth: .infinity)
            }
        }
        .allowsHitTesting(false)
    }

    private func productDragGesture(canvasSize: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { value in
                guard !isHoldingCanvasCompare else { return }

                if dragStartOffset == nil {
                    dragStartOffset = CGPoint(
                        x: viewModel.parameters.framing.normalizedOffsetX,
                        y: viewModel.parameters.framing.normalizedOffsetY
                    )
                    isDraggingProduct = true
                }

                guard let start = dragStartOffset else { return }

                let rawX = min(max(Double(start.x) + Double(value.translation.width / max(canvasSize.width, 1)), -0.5), 0.5)
                let rawY = min(max(Double(start.y) + Double(value.translation.height / max(canvasSize.height, 1)), -0.5), 0.5)

                let snappedX: Double
                if abs(rawX) <= magneticSnapThreshold {
                    snappedX = 0.0
                    if !isSnappedCenterX {
                        isSnappedCenterX = true
                        StudioHaptics.lightImpact()
                    }
                } else {
                    snappedX = rawX
                    isSnappedCenterX = false
                }

                let snappedY: Double
                if abs(rawY) <= magneticSnapThreshold {
                    snappedY = 0.0
                    if !isSnappedCenterY {
                        isSnappedCenterY = true
                        StudioHaptics.lightImpact()
                    }
                } else {
                    snappedY = rawY
                    isSnappedCenterY = false
                }

                viewModel.parameters.framing.normalizedOffsetX = snappedX
                viewModel.parameters.framing.normalizedOffsetY = snappedY
            }
            .onEnded { _ in
                dragStartOffset = nil
                isDraggingProduct = false
                isSnappedCenterX = false
                isSnappedCenterY = false
            }
    }

    private var productPinchGesture: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                guard !isHoldingCanvasCompare else { return }
                if pinchStartScale == nil {
                    pinchStartScale = viewModel.parameters.framing.scale
                }
                guard let baseScale = pinchStartScale else { return }
                let nextScale = min(max(baseScale * Double(value.magnification), 0.35), 1.35)
                viewModel.parameters.framing.scale = nextScale
            }
            .onEnded { _ in
                pinchStartScale = nil
            }
    }

    /// Mantener presionado sobre el lienzo sin arrastrar muestra la imagen original;
    /// al soltar vuelve al estudio editado.
    private var canvasCompareGesture: some Gesture {
        LongPressGesture(minimumDuration: 0.32, maximumDistance: 8)
            .sequenced(before: DragGesture(minimumDistance: 0))
            .onChanged { phase in
                switch phase {
                case .second(true, _):
                    if !isHoldingCanvasCompare && !isDraggingProduct && pinchStartScale == nil {
                        isHoldingCanvasCompare = true
                        StudioHaptics.lightImpact()
                        viewModel.isComparingOriginal = true
                    }
                default:
                    break
                }
            }
            .onEnded { _ in
                if isHoldingCanvasCompare {
                    isHoldingCanvasCompare = false
                    viewModel.isComparingOriginal = false
                }
            }
    }

    // MARK: - Panel Inferior de Altura Fija (Zero-Scroll Bottom Deck)

    private var bottomDeck: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(StudioTheme.border)
                .frame(height: 1)

            // Contenedor de herramientas compacto y de altura fija (sin ScrollView vertical)
            activeControlPanel
                .frame(height: 184)
                .frame(maxWidth: .infinity)

            Rectangle()
                .fill(StudioTheme.border)
                .frame(height: 1)

            // Barra de 4 pestañas principales al alcance del pulgar
            bottomTabBar
        }
        .background(StudioTheme.background)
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
                maskErosionRadius: $viewModel.parameters.maskErosionRadius,
                backgroundStyle: viewModel.parameters.background
            )
        case .framing:
            FramingControlsView(
                framing: $viewModel.parameters.framing,
                onResetFraming: { viewModel.resetFraming() }
            )
        }
    }

    private var bottomTabBar: some View {
        HStack(spacing: 4) {
            ForEach(StudioToolTab.allCases) { tab in
                let isSelected = (viewModel.selectedTab == tab)
                Button {
                    StudioHaptics.selection()
                    viewModel.selectedTab = tab
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: tab.iconName)
                            .font(.body.weight(isSelected ? .semibold : .regular))
                        Text(tab.title)
                            .font(.caption2.weight(isSelected ? .semibold : .medium))
                    }
                    .foregroundStyle(isSelected ? StudioTheme.accent : StudioTheme.textMuted)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(isSelected ? StudioTheme.elevatedSurface : Color.clear)
                    )
                    .overlay {
                        if isSelected {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(StudioTheme.accentBorder, lineWidth: 1)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 6)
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
