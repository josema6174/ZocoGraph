import Foundation
import CoreImage
import CoreImage.CIFilterBuiltins
import CoreGraphics

/// Resultado de cargar una imagen en el motor (metadatos listos para la UI).
public struct LoadedStudioSession: Sendable, Equatable {
    public let originalPixelSize: CGSize
    public let previewPixelSize: CGSize
    public let availableInstanceCount: Int
    public let selectedInstanceCount: Int

    public init(
        originalPixelSize: CGSize,
        previewPixelSize: CGSize,
        availableInstanceCount: Int = 1,
        selectedInstanceCount: Int = 1
    ) {
        self.originalPixelSize = originalPixelSize
        self.previewPixelSize = previewPixelSize
        self.availableInstanceCount = availableInstanceCount
        self.selectedInstanceCount = selectedInstanceCount
    }
}

/// Resultado de tocar sobre el lienzo para sumar o quitar un objeto secundario.
public enum InstanceToggleResult: Sendable, Equatable {
    case added(selectedCount: Int)
    case removed(selectedCount: Int)
    case unchanged
}

/// Actor principal del motor gráfico (Etapa 4 y coordinación de Doble Resolución).
///
/// Reglas arquitectónicas implementadas:
/// - **Zero-Copy:** Mantiene todo el grafo en GPU (`CIImage` / `MTLTexture`) usando el
///   único `CIContext` compartido de `MetalContextProvider`, sin convertir nunca a `UIImage`.
/// - **Doble Resolución:**
///   - *Modo Edición (Preview):* Evalúa el grafo sobre fuentes cacheadas en GPU con lado mayor `<= 1080px`.
///   - *Modo Exportación (Full-Res):* Evalúa **exactamente el mismo método `buildCompositionGraph`**
///     sobre la imagen y máscara originales a resolución nativa completa.
public actor StudioRenderEngine {

    public static let previewMaxDimension: CGFloat = 1080.0
    public static let referenceDimension: Double = 1080.0

    private let metalProvider: MetalContextProvider
    private let segmentationService: SegmentationService

    private struct SessionAssets {
        let fullResSource: CIImage
        var fullResRawMask: CIImage
        let fullResPixelSize: CGSize

        let previewSource: CIImage
        var previewRawMask: CIImage
        let previewPixelSize: CGSize

        /// Bounding box normalizado `[0, 1] x [0, 1]` del producto real en coordenadas CoreImage
        /// (origen inferior-izquierdo). Compartido entre Preview y Exportación Full-Res.
        var normalizedSubjectBounds: CGRect

        /// Contexto de instancias Vision para alternar accesorios secundarios mediante toque.
        let instanceContext: InstanceSegmentationContext?
        var selectedInstances: IndexSet
    }

    private var session: SessionAssets?

    public init(
        metalProvider: MetalContextProvider,
        segmentationService: SegmentationService = SegmentationService()
    ) {
        self.metalProvider = metalProvider
        self.segmentationService = segmentationService
    }

    /// Acceso seguro al proveedor Metal compartido para renderizar `CIImage` directo en `MTKView`.
    public nonisolated var sharedMetalProvider: MetalContextProvider {
        metalProvider
    }

    // MARK: - Carga de Sesión (Etapas 1 y 2 + Caché Preview ≤1080px)

    /// Procesa los datos crudos de cámara o galería:
    /// 1. Normaliza orientación EXIF (Etapa 1).
    /// 2. Ejecuta segmentación Vision en ANE (Etapa 2).
    /// 3. Genera y cachea en GPU la versión Preview (máx. 1080px).
    public func loadImage(from imageData: Data) async throws -> LoadedStudioSession {
        let normalized = try OrientationNormalizer.normalize(imageData: imageData)
        let segmented = try await segmentationService.segmentProduct(from: normalized)
        return try prepareSession(from: segmented)
    }

    /// Variante directa para testing o entradas `CIImage` ya construidas con su máscara.
    public func loadPresegmented(
        subjectImage: CIImage,
        rawMask: CIImage,
        orientation: CGImagePropertyOrientation = .up
    ) throws -> LoadedStudioSession {
        let normalizedSubject = try OrientationNormalizer.normalize(
            ciImage: subjectImage,
            orientation: orientation
        )
        let normalizedMask = try OrientationNormalizer.normalize(
            ciImage: rawMask,
            orientation: orientation
        )
        let output = SegmentationOutput(
            subjectImage: normalizedSubject.image,
            rawMask: normalizedMask.image,
            pixelSize: normalizedSubject.pixelSize
        )
        return try prepareSession(from: output)
    }

    private func prepareSession(from segmented: SegmentationOutput) throws -> LoadedStudioSession {
        let fullSize = segmented.pixelSize
        let maxSide = max(fullSize.width, fullSize.height)

        let normalizedBounds = MaskRefinementFilter.computeNormalizedSubjectBounds(
            mask: segmented.rawMask,
            context: metalProvider.ciContext
        )

        let previewScale = min(1.0, Self.previewMaxDimension / max(maxSide, 1.0))
        let previewSourceRaw: CIImage
        let previewMaskRaw: CIImage

        if previewScale < 1.0 {
            previewSourceRaw = downsample(segmented.subjectImage, scale: previewScale)
            previewMaskRaw = downsample(segmented.rawMask, scale: previewScale)
        } else {
            previewSourceRaw = segmented.subjectImage
            previewMaskRaw = segmented.rawMask
        }

        // Cacheamos las entradas de preview en texturas GPU privadas para edición fluida a 60 FPS.
        let bakedPreviewSource = (try? metalProvider.bakeToGPUImage(previewSourceRaw)) ?? previewSourceRaw
        let bakedPreviewMask = (try? metalProvider.bakeToGPUImage(previewMaskRaw)) ?? previewMaskRaw

        let assets = SessionAssets(
            fullResSource: segmented.subjectImage,
            fullResRawMask: segmented.rawMask,
            fullResPixelSize: fullSize,
            previewSource: bakedPreviewSource,
            previewRawMask: bakedPreviewMask,
            previewPixelSize: bakedPreviewSource.extent.size,
            normalizedSubjectBounds: normalizedBounds,
            instanceContext: segmented.instanceContext,
            selectedInstances: segmented.selectedInstances
        )
        self.session = assets

        let totalInstances = max(1, segmented.instanceContext?.allInstances.count ?? 1)
        return LoadedStudioSession(
            originalPixelSize: assets.fullResPixelSize,
            previewPixelSize: assets.previewPixelSize,
            availableInstanceCount: totalInstances,
            selectedInstanceCount: max(1, segmented.selectedInstances.count)
        )
    }

    // MARK: - Selección Interactiva de Instancias Secundarias (Toque en Lienzo)

    /// Alterna (añade o quita) una instancia detectada por Vision al tocar una coordenada
    /// normalizada en el lienzo SwiftUI (`x ∈ [0, 1]` izq→der, `y ∈ [0, 1]` arriba→abajo).
    ///
    /// Conversión de coordenadas SwiftUI → CoreImage → Fuente:
    /// 1. `ciCanvasPoint = (nx * canvasW, (1 - ny) * canvasH)` (inversión vertical SwiftUI → CoreImage).
    /// 2. Se aplica la inversa de `subjectTransform` para obtener las coordenadas en la imagen fuente.
    /// 3. Se consulta `InstanceSegmentationContext` para identificar la instancia tocada.
    public func toggleInstance(
        atNormalizedSwiftUICanvasPoint point: CGPoint,
        framing: FramingParameters
    ) throws -> InstanceToggleResult {
        guard var currentSession = session,
              let context = currentSession.instanceContext,
              context.allInstances.count > 1 else {
            return .unchanged
        }

        let canvasSize = framing.aspectRatio.canvasSize(maxDimension: Self.previewMaxDimension)
        let (subjectTransform, _) = computeSubjectPlacement(
            sourceSize: currentSession.previewPixelSize,
            normalizedSubjectBounds: currentSession.normalizedSubjectBounds,
            canvasSize: canvasSize,
            framing: framing
        )

        // Conversión explícita SwiftUI (+Y abajo) → CoreImage (+Y arriba).
        let ciCanvasPoint = CGPoint(
            x: point.x * canvasSize.width,
            y: (1.0 - point.y) * canvasSize.height
        )

        let sourcePoint = ciCanvasPoint.applying(subjectTransform.inverted())
        let normSourcePoint = CGPoint(
            x: sourcePoint.x / max(currentSession.previewPixelSize.width, 1.0),
            y: sourcePoint.y / max(currentSession.previewPixelSize.height, 1.0)
        )

        guard let tappedID = context.instanceID(atNormalizedCoreImagePoint: normSourcePoint) else {
            return .unchanged
        }

        var updatedSelection = currentSession.selectedInstances
        let wasSelected = updatedSelection.contains(tappedID)

        if wasSelected {
            // Nunca dejamos 0 objetos seleccionados.
            guard updatedSelection.count > 1 else {
                return .unchanged
            }
            updatedSelection.remove(tappedID)
        } else {
            updatedSelection.insert(tappedID)
        }

        let newFullMask = try context.generateAlignedMask(for: updatedSelection)
        let newBounds = MaskRefinementFilter.computeNormalizedSubjectBounds(
            mask: newFullMask,
            context: metalProvider.ciContext
        )

        let maxSide = max(currentSession.fullResPixelSize.width, currentSession.fullResPixelSize.height)
        let previewScale = min(1.0, Self.previewMaxDimension / max(maxSide, 1.0))
        let newPreviewMaskRaw = previewScale < 1.0
            ? downsample(newFullMask, scale: previewScale)
            : newFullMask
        let bakedNewPreviewMask = (try? metalProvider.bakeToGPUImage(newPreviewMaskRaw)) ?? newPreviewMaskRaw

        currentSession.fullResRawMask = newFullMask
        currentSession.previewRawMask = bakedNewPreviewMask
        currentSession.normalizedSubjectBounds = newBounds
        currentSession.selectedInstances = updatedSelection
        self.session = currentSession

        return wasSelected
            ? .removed(selectedCount: updatedSelection.count)
            : .added(selectedCount: updatedSelection.count)
    }

    // MARK: - Vista Previa en Tiempo Real (≤1080px)

    /// Construye la `CIImage` de vista previa a ≤1080px para ser dibujada directamente en GPU (`MTKView`).
    public func renderPreview(
        parameters: StudioParameters,
        showOriginal: Bool = false
    ) throws -> CIImage {
        guard let session else {
            throw StudioError.renderFailed("No hay ninguna imagen cargada en el estudio.")
        }

        let canvasSize = parameters.framing.aspectRatio.canvasSize(
            maxDimension: Self.previewMaxDimension
        )

        if showOriginal {
            return fitOriginalForComparison(
                session.previewSource,
                canvasSize: canvasSize
            )
        }

        return buildCompositionGraph(
            sourceImage: session.previewSource,
            rawMask: session.previewRawMask,
            normalizedSubjectBounds: session.normalizedSubjectBounds,
            canvasSize: canvasSize,
            parameters: parameters
        )
    }

    /// Calcula las dimensiones exactas en píxeles de la exportación Full-Res para un preset dado.
    public func fullResolutionOutputSize(for aspectRatio: AspectRatioPreset) -> CGSize? {
        guard let session else { return nil }
        let nativeMax = max(session.fullResPixelSize.width, session.fullResPixelSize.height)
        return aspectRatio.canvasSize(maxDimension: nativeMax)
    }

    // MARK: - Exportación Full-Res (Mismo Grafo CIImage a Resolución Nativa)

    /// Renderiza exactamente el mismo grafo `CIImage` a resolución original completa y escribe
    /// el archivo PNG (con opción de transparencia) o JPEG de alta calidad en disco.
    public func exportFullResolution(
        parameters: StudioParameters,
        configuration: ExportConfiguration
    ) throws -> ExportedArtifact {
        guard let session else {
            throw StudioError.exportFailed("No hay ninguna imagen cargada para exportar.")
        }

        var exportParams = parameters
        if configuration.format == .png && configuration.transparentBackground {
            exportParams.background = .transparent
        }

        let nativeMax = max(session.fullResPixelSize.width, session.fullResPixelSize.height)
        let canvasSize = exportParams.framing.aspectRatio.canvasSize(maxDimension: nativeMax)

        let fullResGraph = buildCompositionGraph(
            sourceImage: session.fullResSource,
            rawMask: session.fullResRawMask,
            normalizedSubjectBounds: session.normalizedSubjectBounds,
            canvasSize: canvasSize,
            parameters: exportParams
        )

        let tempDirectory = FileManager.default.temporaryDirectory
        let fileName = "ZocoGraph_\(Int(Date().timeIntervalSince1970)).\(configuration.format.fileExtension)"
        let outputURL = tempDirectory.appendingPathComponent(fileName)

        let data: Data?
        switch configuration.format {
        case .png:
            data = metalProvider.ciContext.pngRepresentation(
                of: fullResGraph,
                format: .RGBA8,
                colorSpace: metalProvider.colorSpace,
                options: [:]
            )
        case .jpeg:
            data = metalProvider.ciContext.jpegRepresentation(
                of: fullResGraph,
                colorSpace: metalProvider.colorSpace,
                options: [
                    CIImageRepresentationOption(
                        rawValue: kCGImageDestinationLossyCompressionQuality as String
                    ): configuration.jpegQuality
                ]
            )
        }

        guard let encodedData = data else {
            throw StudioError.exportFailed("CoreImage no pudo codificar la imagen en formato \(configuration.format.displayName).")
        }

        do {
            try encodedData.write(to: outputURL, options: .atomic)
        } catch {
            throw StudioError.exportFailed(error.localizedDescription)
        }

        return ExportedArtifact(
            fileURL: outputURL,
            format: configuration.format,
            pixelSize: canvasSize,
            byteCount: encodedData.count
        )
    }

    // MARK: - Grafo Único de Composición (Etapas 3 y 4)

    /// Construye el grafo completo `CIImage` usado de forma idéntica por Preview y Export Full-Res.
    ///
    /// Orden de composición obligatorio:
    /// `Fondo → Sombra proyectada → Sombra de contacto → Producto (Color + Light Wrap)`
    public nonisolated func buildCompositionGraph(
        sourceImage: CIImage,
        rawMask: CIImage,
        normalizedSubjectBounds: CGRect,
        canvasSize: CGSize,
        parameters: StudioParameters
    ) -> CIImage {
        let canvasRect = CGRect(origin: .zero, size: canvasSize)
        let resolutionScale = Double(max(canvasSize.width, canvasSize.height)) / Self.referenceDimension

        // --- ETAPA 3: Refinamiento de bordes (Alpha Matting) ---
        let sourceScale = Double(max(sourceImage.extent.width, sourceImage.extent.height)) / Self.referenceDimension
        let refinedMask = MaskRefinementFilter.refine(
            rawMask: rawMask,
            guideImage: sourceImage,
            erosionRadiusPx: parameters.maskErosionRadius,
            resolutionScale: sourceScale
        )

        // --- ENCUADRE AUTOMÁTICO POR BOUNDING BOX Y RECORTE ESTRICTO ---
        let (subjectTransform, subjectFrameInCanvas, subjectCropRectInSource) = computeSubjectPlacementWithCrop(
            sourceSize: sourceImage.extent.size,
            normalizedSubjectBounds: normalizedSubjectBounds,
            canvasSize: canvasSize,
            framing: parameters.framing
        )

        // Recortamos el producto y su máscara al rectángulo del sujeto con margen holgado
        // para anti-aliasing y componemos la máscara sobre negro opaco (R = 0, A = 1)
        // evitando cortes rectos y fugas alfa en sombras y Light Wrap.
        let bleed = CGFloat(max(12.0, 12.0 * sourceScale))
        let safeCropRect = subjectCropRectInSource
            .insetBy(dx: -bleed, dy: -bleed)
            .intersection(sourceImage.extent)

        let opaqueBlack = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 1))
        let croppedSource = sourceImage.cropped(to: safeCropRect)
        let croppedMask = refinedMask
            .cropped(to: safeCropRect)
            .composited(over: opaqueBlack)
            .cropped(to: safeCropRect)

        let positionedSource = croppedSource.transformed(by: subjectTransform)
        let positionedMask = croppedMask.transformed(by: subjectTransform)

        // --- ETAPA 4A: Ajustes de color exclusivos del producto (Studio Polish + Relighting) ---
        let colorAdjustedProduct = applyProductColorAdjustments(
            to: positionedSource,
            lighting: parameters.lighting,
            backgroundStyle: parameters.background
        )

        // Recortamos el producto usando la máscara refinada (transparente fuera del producto).
        let clearCanvas = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 0))
            .cropped(to: canvasRect)
        let blendWithMask = CIFilter.blendWithMask()
        blendWithMask.inputImage = colorAdjustedProduct
        blendWithMask.backgroundImage = clearCanvas
        blendWithMask.maskImage = positionedMask
        let cutOutProduct = (blendWithMask.outputImage ?? colorAdjustedProduct)
            .cropped(to: canvasRect)

        // --- ETAPA 4B: Light Wrap (Shader Metal personalizado 1%–3% en bordes) ---
        let wrappedProduct = applyLightWrap(
            product: cutOutProduct,
            mask: positionedMask,
            backgroundColor: parameters.background.dominantColor,
            intensity: parameters.lighting.lightWrapIntensity,
            resolutionScale: resolutionScale,
            canvasRect: canvasRect
        )

        // --- ETAPA 4C: Fondo ---
        let backgroundLayer = BackgroundGenerator.makeBackground(
            style: parameters.background,
            canvasSize: canvasSize
        )

        // --- ETAPA 4D y 4E: Doble Sombra Tintada con CIMultiplyCompositing (Cast → Contact) ---
        let composite = ShadowComposer.applyStudioShadows(
            over: backgroundLayer,
            positionedMask: positionedMask,
            subjectFrameInCanvas: subjectFrameInCanvas,
            backgroundStyle: parameters.background,
            contactParameters: parameters.contactShadow,
            castParameters: parameters.castShadow,
            resolutionScale: resolutionScale,
            canvasRect: canvasRect
        )

        // --- COMPOSICIÓN FINAL: Producto encima de las sombras y el fondo ---
        let finalImage = wrappedProduct.composited(over: composite)
        return finalImage.cropped(to: canvasRect)
    }

    // MARK: - Helpers de Transformación, Color y Light Wrap

    /// Calcula la transformación afín del producto y su rectángulo resultante en el lienzo.
    ///
    /// Conversión de coordenadas SwiftUI → CoreImage:
    /// - `framing.normalizedOffsetY` proviene de gestos/sliders en SwiftUI (`+Y` hacia abajo).
    /// - En CoreImage el eje Y crece hacia arriba, por lo que invertimos su signo:
    ///   `ciOffsetY = -framing.normalizedOffsetY * canvasSize.height`.
    public nonisolated func computeSubjectPlacement(
        sourceSize: CGSize,
        normalizedSubjectBounds: CGRect,
        canvasSize: CGSize,
        framing: FramingParameters
    ) -> (transform: CGAffineTransform, subjectFrameInCanvas: CGRect) {
        let result = computeSubjectPlacementWithCrop(
            sourceSize: sourceSize,
            normalizedSubjectBounds: normalizedSubjectBounds,
            canvasSize: canvasSize,
            framing: framing
        )
        return (result.transform, result.subjectFrameInCanvas)
    }

    private nonisolated func computeSubjectPlacementWithCrop(
        sourceSize: CGSize,
        normalizedSubjectBounds: CGRect,
        canvasSize: CGSize,
        framing: FramingParameters
    ) -> (transform: CGAffineTransform, subjectFrameInCanvas: CGRect, subjectCropRectInSource: CGRect) {
        let subjectRectInSource = CGRect(
            x: normalizedSubjectBounds.origin.x * sourceSize.width,
            y: normalizedSubjectBounds.origin.y * sourceSize.height,
            width: max(normalizedSubjectBounds.width * sourceSize.width, 1.0),
            height: max(normalizedSubjectBounds.height * sourceSize.height, 1.0)
        )

        // Margen equilibrado proporcional al lado mayor del lienzo (~18% por defecto → producto ocupa ~64%–72%).
        let referenceSide = max(canvasSize.width, canvasSize.height)
        let marginPx = min(
            CGFloat(framing.margin) * referenceSide,
            min(canvasSize.width, canvasSize.height) * 0.40
        )
        let availableWidth = max(canvasSize.width - 2.0 * marginPx, 2.0)
        let availableHeight = max(canvasSize.height - 2.0 * marginPx, 2.0)

        let fitScale = min(
            availableWidth / subjectRectInSource.width,
            availableHeight / subjectRectInSource.height
        )
        let finalScale = fitScale * CGFloat(framing.scale)

        let scaledWidth = subjectRectInSource.width * finalScale
        let scaledHeight = subjectRectInSource.height * finalScale

        // Conversión explícita de desplazamiento SwiftUI (+Y abajo) → CoreImage (+Y arriba).
        let ciOffsetX = CGFloat(framing.normalizedOffsetX) * canvasSize.width
        let ciOffsetY = -CGFloat(framing.normalizedOffsetY) * canvasSize.height

        let targetOriginX = (canvasSize.width - scaledWidth) * 0.5 + ciOffsetX
        let targetOriginY = (canvasSize.height - scaledHeight) * 0.5 + ciOffsetY

        let transform = CGAffineTransform(
            translationX: -subjectRectInSource.origin.x,
            y: -subjectRectInSource.origin.y
        )
        .concatenating(CGAffineTransform(scaleX: finalScale, y: finalScale))
        .concatenating(CGAffineTransform(translationX: targetOriginX, y: targetOriginY))

        let frameInCanvas = CGRect(
            x: targetOriginX,
            y: targetOriginY,
            width: scaledWidth,
            height: scaledHeight
        )
        return (transform, frameInCanvas, subjectRectInSource)
    }

    /// Aplica revelado sutil de estudio (*Studio Polish* compatible con espacio lineal GPU:
    /// leve realce fotográfico `+0.08 EV` que mantiene blancos luminosos sin lavar negros,
    /// `contrast * 1.02`, `saturation: 1.04` y armonización suave ~5% hacia el fondo)
    /// combinado con los ajustes manuales del usuario.
    private nonisolated func applyProductColorAdjustments(
        to productImage: CIImage,
        lighting: ProductLightingParameters,
        backgroundStyle: BackgroundStyle
    ) -> CIImage {
        var current = productImage

        // En espacio de trabajo `extendedLinearSRGB`, usamos exposición fotográfica (+0.08 EV)
        // en lugar de `brightness` aditivo para iluminar blancos manteniendo negros profundos.
        let effectiveExposure = lighting.exposure + 0.08
        if abs(effectiveExposure) > 0.001 {
            let exposureFilter = CIFilter.exposureAdjust()
            exposureFilter.inputImage = current
            exposureFilter.ev = Float(effectiveExposure)
            current = exposureFilter.outputImage ?? current
        }

        let effectiveContrast = min(max(lighting.contrast * 1.02, 0.5), 1.55)
        let controls = CIFilter.colorControls()
        controls.inputImage = current
        controls.contrast = Float(effectiveContrast)
        controls.brightness = 0.0
        controls.saturation = 1.04
        current = controls.outputImage ?? current

        // Armonización muy sutil de balance de blancos (~5% hacia el fondo) sumada al ajuste manual.
        // En `CITemperatureAndTint`, subir `neutral.x` respecto a `targetNeutral.x` (6500K)
        // compensa luz fría añadiendo calidez; bajarlo enfría hacia azul.
        let autoBackgroundShift = estimatedBackgroundTemperatureShift(for: backgroundStyle)
        let totalTemperatureShift = min(max(lighting.temperatureShift + autoBackgroundShift, -2000.0), 2000.0)

        if abs(totalTemperatureShift) > 1.0 {
            let tempFilter = CIFilter.temperatureAndTint()
            tempFilter.inputImage = current
            tempFilter.neutral = CIVector(x: CGFloat(6500.0 + totalTemperatureShift), y: 0.0)
            tempFilter.targetNeutral = CIVector(x: 6500.0, y: 0.0)
            current = tempFilter.outputImage ?? current
        }

        return current
    }

    /// Estima un desplazamiento mínimo de temperatura (~5%) hacia el tono del fondo activo
    /// para quitar dominantes frías sin amarillear porcelana ni productos blancos.
    private nonisolated func estimatedBackgroundTemperatureShift(for style: BackgroundStyle) -> Double {
        guard !style.isTransparent else { return 0.0 }
        let bg = style.dominantColor
        let warmthIndex = bg.red - bg.blue
        guard abs(warmthIndex) > 0.015 else { return 0.0 }
        return min(max(warmthIndex * 360.0, -120.0), 120.0)
    }

    /// Ejecuta el shader Metal `lightWrapKernel` (1%–3% del color del fondo en el perímetro).
    private nonisolated func applyLightWrap(
        product: CIImage,
        mask: CIImage,
        backgroundColor: StudioColor,
        intensity: Double,
        resolutionScale: Double,
        canvasRect: CGRect
    ) -> CIImage {
        let clampedIntensity = min(max(intensity, 0.0), 0.03)
        guard clampedIntensity > 0.0001 else {
            return product
        }

        let wrapWidth = Float(max(2.0, 5.0 * resolutionScale))

        if let kernel = metalProvider.lightWrapKernel {
            let bgVector = CIVector(
                x: CGFloat(backgroundColor.red),
                y: CGFloat(backgroundColor.green),
                z: CGFloat(backgroundColor.blue),
                w: 1.0
            )
            let expand = CGFloat(ceil(wrapWidth))

            if let wrapped = kernel.apply(
                extent: canvasRect,
                roiCallback: { index, rect in
                    // El sampler 0 (`subject`) lee en la coordenada exacta;
                    // el sampler 1 (`mask`) muestrea un anillo de radio `wrapWidth`.
                    return index == 1 ? rect.insetBy(dx: -expand, dy: -expand) : rect
                },
                arguments: [
                    product,
                    mask,
                    bgVector,
                    NSNumber(value: wrapWidth),
                    NSNumber(value: Float(clampedIntensity))
                ]
            ) {
                return wrapped.cropped(to: canvasRect)
            }
        }

        // Fallback GPU CoreImage puro (si el bundle de test no incluye el metallib):
        // Obtiene el anillo perimetral (`refinedMask - erodedMask`) suavizado para evitar bandas.
        let innerErosion = CIFilter.morphologyMinimum()
        innerErosion.inputImage = mask.clampedToExtent()
        innerErosion.radius = wrapWidth
        let innerMask = (innerErosion.outputImage ?? mask).cropped(to: canvasRect)

        let diff = CIFilter.subtractBlendMode()
        diff.inputImage = innerMask
        diff.backgroundImage = mask
        let rawEdgeMask = (diff.outputImage ?? CIImage.empty()).cropped(to: canvasRect)

        let edgeBlur = CIFilter.gaussianBlur()
        edgeBlur.inputImage = rawEdgeMask.clampedToExtent()
        edgeBlur.radius = max(0.8, wrapWidth * 0.45)
        let edgeMask = (edgeBlur.outputImage ?? rawEdgeMask).cropped(to: canvasRect)

        let tintColor = StudioColor(
            red: backgroundColor.red,
            green: backgroundColor.green,
            blue: backgroundColor.blue,
            alpha: clampedIntensity
        )
        let edgeTint = CIImage(color: BackgroundGenerator.ciColor(from: tintColor))
            .cropped(to: canvasRect)

        let clearCanvas = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 0))
            .cropped(to: canvasRect)
        let maskedTint = CIFilter.blendWithMask()
        maskedTint.inputImage = edgeTint
        maskedTint.backgroundImage = clearCanvas
        maskedTint.maskImage = edgeMask

        return (maskedTint.outputImage ?? clearCanvas)
            .composited(over: product)
            .cropped(to: canvasRect)
    }

    private func downsample(_ image: CIImage, scale: CGFloat) -> CIImage {
        let lanczos = CIFilter.lanczosScaleTransform()
        lanczos.inputImage = image
        lanczos.scale = Float(scale)
        lanczos.aspectRatio = 1.0
        let scaled = lanczos.outputImage ?? image.transformed(
            by: CGAffineTransform(scaleX: scale, y: scale)
        )
        return scaled.transformed(
            by: CGAffineTransform(translationX: -scaled.extent.origin.x, y: -scaled.extent.origin.y)
        )
    }

    private func fitOriginalForComparison(_ source: CIImage, canvasSize: CGSize) -> CIImage {
        let canvasRect = CGRect(origin: .zero, size: canvasSize)
        let scale = min(
            canvasSize.width / max(source.extent.width, 1.0),
            canvasSize.height / max(source.extent.height, 1.0)
        )
        let scaledW = source.extent.width * scale
        let scaledH = source.extent.height * scale
        let tx = (canvasSize.width - scaledW) * 0.5
        let ty = (canvasSize.height - scaledH) * 0.5

        let positioned = source
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            .transformed(by: CGAffineTransform(translationX: tx, y: ty))
        let bg = CIImage(color: CIColor(red: 0.08, green: 0.08, blue: 0.09, alpha: 1.0))
            .cropped(to: canvasRect)
        return positioned.composited(over: bg).cropped(to: canvasRect)
    }
}
