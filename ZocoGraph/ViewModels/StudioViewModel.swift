import Foundation
import Observation
import CoreImage
import CoreGraphics

/// Pestañas de edición del estudio fotográfico.
public enum StudioToolTab: String, CaseIterable, Identifiable, Sendable {
    case background
    case shadows
    case lighting
    case framing

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .background: return "Fondo"
        case .shadows: return "Sombras"
        case .lighting: return "Luz"
        case .framing: return "Encuadre"
        }
    }

    public var iconName: String {
        switch self {
        case .background: return "photo.artframe"
        case .shadows: return "shadow"
        case .lighting: return "sun.max"
        case .framing: return "crop"
        }
    }
}

/// ViewModel principal del Estudio Interactivo (`@Observable`, `@MainActor`).
///
/// Mantiene todos los parámetros de edición y coordina actualizaciones reactivas
/// contra `StudioRenderEngine` sin bloquear el hilo principal ni convertir nunca a `UIImage`.
@Observable
@MainActor
public final class StudioViewModel {

    // MARK: - Parámetros Editables del Estudio
    public var parameters: StudioParameters = .default {
        didSet {
            if parameters != oldValue {
                schedulePreviewRender()
                updateFullResPreviewSizeIfNeeded(previousRatio: oldValue.framing.aspectRatio)
            }
        }
    }

    public var selectedTab: StudioToolTab = .background
    public var isComparingOriginal: Bool = false {
        didSet {
            if isComparingOriginal != oldValue {
                schedulePreviewRender()
            }
        }
    }

    // MARK: - Estado de Sesión y Renderizado (Zero-Copy)
    public private(set) var isSegmenting: Bool = false
    public private(set) var sessionInfo: LoadedStudioSession?
    public private(set) var fullResOutputSize: CGSize?
    /// Última imagen compuesta en GPU (≤1080px) entregada a `MetalPreviewView`.
    public private(set) var previewCIImage: CIImage?
    public private(set) var activeError: StudioError?
    public private(set) var instanceSelectionFeedback: String?

    public var hasSecondaryInstances: Bool {
        (sessionInfo?.availableInstanceCount ?? 1) > 1
    }

    // MARK: - Estado de Exportación Full-Res
    public var exportConfiguration: ExportConfiguration = ExportConfiguration()
    public private(set) var isExporting: Bool = false
    public private(set) var isSavingToPhotos: Bool = false
    public private(set) var exportedArtifact: ExportedArtifact?
    public private(set) var didSaveToPhotos: Bool = false
    public private(set) var exportError: StudioError?

    public let metalProvider: MetalContextProvider
    private let renderEngine: StudioRenderEngine
    private let photoLibraryService: PhotoLibraryService

    private var previewRenderTask: Task<Void, Never>?
    private var feedbackClearTask: Task<Void, Never>?
    private var renderGeneration: UInt64 = 0

    public init(
        renderEngine: StudioRenderEngine,
        photoLibraryService: PhotoLibraryService = PhotoLibraryService()
    ) {
        self.renderEngine = renderEngine
        self.metalProvider = renderEngine.sharedMetalProvider
        self.photoLibraryService = photoLibraryService
    }

    // MARK: - Carga y Segmentación Automática

    public func loadProductImage(data: Data) async {
        previewRenderTask?.cancel()
        isSegmenting = true
        activeError = nil
        exportedArtifact = nil
        didSaveToPhotos = false
        defer { isSegmenting = false }

        do {
            let loaded = try await renderEngine.loadImage(from: data)
            self.sessionInfo = loaded
            self.fullResOutputSize = await renderEngine.fullResolutionOutputSize(
                for: parameters.framing.aspectRatio
            )
            await renderPreviewNow()
        } catch let error as StudioError {
            self.activeError = error
        } catch {
            self.activeError = .segmentationFailed(error.localizedDescription)
        }
    }

    // MARK: - Acciones de Edición

    public func resetAllParameters() {
        parameters = .default
    }

    public func resetFraming() {
        parameters.framing = FramingParameters(aspectRatio: parameters.framing.aspectRatio)
    }

    /// Actualiza el desplazamiento interactivo del producto desde gestos en pantalla.
    /// Los valores ya están normalizados en el espacio SwiftUI (`+Y` hacia abajo);
    /// `StudioRenderEngine` realiza la conversión documentada a CoreImage (`+Y` hacia arriba).
    public func applyNormalizedDrag(deltaX: Double, deltaY: Double) {
        let nextX = min(max(parameters.framing.normalizedOffsetX + deltaX, -0.5), 0.5)
        let nextY = min(max(parameters.framing.normalizedOffsetY + deltaY, -0.5), 0.5)
        parameters.framing.normalizedOffsetX = nextX
        parameters.framing.normalizedOffsetY = nextY
    }

    public func dismissError() {
        activeError = nil
    }

    /// Alterna (añade o quita) un objeto secundario cercano al tocar sobre el lienzo.
    @discardableResult
    public func handleCanvasTap(normalizedSwiftUIPoint point: CGPoint) async -> Bool {
        guard hasSecondaryInstances, !isSegmenting, !isComparingOriginal else {
            return false
        }

        do {
            let result = try await renderEngine.toggleInstance(
                atNormalizedSwiftUICanvasPoint: point,
                framing: parameters.framing
            )
            switch result {
            case .added(let count):
                updateSessionSelectedCount(count)
                showTransientFeedback("Objeto añadido")
                await renderPreviewNow()
                return true
            case .removed(let count):
                updateSessionSelectedCount(count)
                showTransientFeedback("Objeto quitado")
                await renderPreviewNow()
                return true
            case .unchanged:
                return false
            }
        } catch let error as StudioError {
            activeError = error
            return false
        } catch {
            activeError = .renderFailed(error.localizedDescription)
            return false
        }
    }

    private func updateSessionSelectedCount(_ count: Int) {
        guard let current = sessionInfo else { return }
        sessionInfo = LoadedStudioSession(
            originalPixelSize: current.originalPixelSize,
            previewPixelSize: current.previewPixelSize,
            availableInstanceCount: current.availableInstanceCount,
            selectedInstanceCount: count
        )
    }

    private func showTransientFeedback(_ message: String) {
        feedbackClearTask?.cancel()
        instanceSelectionFeedback = message
        feedbackClearTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1500))
            guard !Task.isCancelled else { return }
            self?.instanceSelectionFeedback = nil
        }
    }

    // MARK: - Renderizado Reactivo a 60 FPS (Coalesced)

    private func schedulePreviewRender() {
        guard sessionInfo != nil else { return }
        previewRenderTask?.cancel()
        renderGeneration &+= 1
        let targetGeneration = renderGeneration
        let snapshotParams = parameters
        let compareOriginal = isComparingOriginal

        previewRenderTask = Task { [weak self] in
            guard let self else { return }
            do {
                let image = try await self.renderEngine.renderPreview(
                    parameters: snapshotParams,
                    showOriginal: compareOriginal
                )
                guard !Task.isCancelled, self.renderGeneration == targetGeneration else {
                    return
                }
                self.previewCIImage = image
            } catch let error as StudioError {
                guard !Task.isCancelled else { return }
                self.activeError = error
            } catch {
                guard !Task.isCancelled else { return }
                self.activeError = .renderFailed(error.localizedDescription)
            }
        }
    }

    private func renderPreviewNow() async {
        let snapshotParams = parameters
        let compareOriginal = isComparingOriginal
        do {
            let image = try await renderEngine.renderPreview(
                parameters: snapshotParams,
                showOriginal: compareOriginal
            )
            self.previewCIImage = image
        } catch let error as StudioError {
            self.activeError = error
        } catch {
            self.activeError = .renderFailed(error.localizedDescription)
        }
    }

    private func updateFullResPreviewSizeIfNeeded(previousRatio: AspectRatioPreset) {
        let nextRatio = parameters.framing.aspectRatio
        guard nextRatio != previousRatio else { return }
        Task { [weak self] in
            guard let self else { return }
            self.fullResOutputSize = await self.renderEngine.fullResolutionOutputSize(for: nextRatio)
        }
    }

    // MARK: - Exportación Full-Res

    public func prepareExportSheet() {
        exportedArtifact = nil
        didSaveToPhotos = false
        exportError = nil
        Task { [weak self] in
            guard let self else { return }
            self.fullResOutputSize = await self.renderEngine.fullResolutionOutputSize(
                for: self.parameters.framing.aspectRatio
            )
        }
    }

    public func generateFullResolutionExport() async {
        guard !isExporting else { return }
        isExporting = true
        exportError = nil
        didSaveToPhotos = false
        defer { isExporting = false }

        let snapshotParams = parameters
        let snapshotConfig = exportConfiguration

        do {
            let artifact = try await renderEngine.exportFullResolution(
                parameters: snapshotParams,
                configuration: snapshotConfig
            )
            self.exportedArtifact = artifact
        } catch let error as StudioError {
            self.exportError = error
        } catch {
            self.exportError = .exportFailed(error.localizedDescription)
        }
    }

    public func saveExportToPhotoLibrary() async {
        if exportedArtifact == nil {
            await generateFullResolutionExport()
        }
        guard let artifact = exportedArtifact else { return }

        isSavingToPhotos = true
        exportError = nil
        defer { isSavingToPhotos = false }

        do {
            try await photoLibraryService.saveImageFile(at: artifact.fileURL)
            self.didSaveToPhotos = true
        } catch let error as StudioError {
            self.exportError = error
        } catch {
            self.exportError = .photoSaveFailed(error.localizedDescription)
        }
    }
}
