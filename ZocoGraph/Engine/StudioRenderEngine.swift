import Foundation
import CoreImage
import CoreImage.CIFilterBuiltins
import CoreGraphics

/// Resultado de cargar una imagen en el motor (metadatos listos para la UI).
public struct LoadedStudioSession: Sendable, Equatable {
    public let originalPixelSize: CGSize
    public let previewPixelSize: CGSize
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
        let fullResRawMask: CIImage
        let fullResPixelSize: CGSize

        let previewSource: CIImage
        let previewRawMask: CIImage
        let previewPixelSize: CGSize

        /// Bounding box normalizado `[0, 1] x [0, 1]` del producto real en coordenadas CoreImage
        /// (origen inferior-izquierdo). Compartido entre Preview y Exportación Full-Res.
        let normalizedSubjectBounds: CGRect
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
            normalizedSubjectBounds: normalizedBounds
        )
        self.session = assets

        return LoadedStudioSession(
            originalPixelSize: assets.fullResPixelSize,
            previewPixelSize: assets.previewPixelSize
        )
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

        // --- ENCUADRE DEL SUJETO SOBRE EL LIENZO ---
        let (subjectTransform, subjectFrameInCanvas) = computeSubjectPlacement(
            sourceSize: sourceImage.extent.size,
            normalizedSubjectBounds: normalizedSubjectBounds,
            canvasSize: canvasSize,
            framing: parameters.framing
        )

        let positionedSource = sourceImage.transformed(by: subjectTransform)
        let positionedMask = refinedMask.transformed(by: subjectTransform)

        // --- ETAPA 4A: Ajustes de color exclusivos del producto ---
        let colorAdjustedProduct = applyProductColorAdjustments(
            to: positionedSource,
            lighting: parameters.lighting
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
        var composite = BackgroundGenerator.makeBackground(
            style: parameters.background,
            canvasSize: canvasSize
        )

        // --- ETAPA 4D: Sombra proyectada (Cast Shadow) ---
        if let castShadow = ShadowComposer.makeCastShadow(
            positionedMask: positionedMask,
            subjectFrameInCanvas: subjectFrameInCanvas,
            parameters: parameters.castShadow,
            resolutionScale: resolutionScale,
            canvasRect: canvasRect
        ) {
            composite = castShadow.composited(over: composite)
        }

        // --- ETAPA 4E: Sombra de contacto (Contact Shadow) ---
        if let contactShadow = ShadowComposer.makeContactShadow(
            positionedMask: positionedMask,
            subjectFrameInCanvas: subjectFrameInCanvas,
            parameters: parameters.contactShadow,
            resolutionScale: resolutionScale,
            canvasRect: canvasRect
        ) {
            composite = contactShadow.composited(over: composite)
        }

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
        let subjectRectInSource = CGRect(
            x: normalizedSubjectBounds.origin.x * sourceSize.width,
            y: normalizedSubjectBounds.origin.y * sourceSize.height,
            width: max(normalizedSubjectBounds.width * sourceSize.width, 1.0),
            height: max(normalizedSubjectBounds.height * sourceSize.height, 1.0)
        )

        let marginPx = CGFloat(framing.margin) * min(canvasSize.width, canvasSize.height)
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
        return (transform, frameInCanvas)
    }

    /// Aplica exposición, contraste y temperatura exclusivamente sobre el producto.
    private nonisolated func applyProductColorAdjustments(
        to productImage: CIImage,
        lighting: ProductLightingParameters
    ) -> CIImage {
        var current = productImage

        if abs(lighting.exposure) > 0.001 {
            let exposureFilter = CIFilter.exposureAdjust()
            exposureFilter.inputImage = current
            exposureFilter.ev = Float(lighting.exposure)
            current = exposureFilter.outputImage ?? current
        }

        if abs(lighting.contrast - 1.0) > 0.001 {
            let controls = CIFilter.colorControls()
            controls.inputImage = current
            controls.contrast = Float(lighting.contrast)
            controls.brightness = 0.0
            controls.saturation = 1.0
            current = controls.outputImage ?? current
        }

        if abs(lighting.temperatureShift) > 1.0 {
            let tempFilter = CIFilter.temperatureAndTint()
            tempFilter.inputImage = current
            tempFilter.neutral = CIVector(x: 6500.0, y: 0.0)
            tempFilter.targetNeutral = CIVector(
                x: CGFloat(6500.0 + lighting.temperatureShift),
                y: 0.0
            )
            current = tempFilter.outputImage ?? current
        }

        return current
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
        // Obtiene el perímetro restando una máscara erosionada a la máscara original.
        let innerErosion = CIFilter.morphologyMinimum()
        innerErosion.inputImage = mask.clampedToExtent()
        innerErosion.radius = wrapWidth
        let innerMask = (innerErosion.outputImage ?? mask).cropped(to: canvasRect)

        let diff = CIFilter.subtractBlendMode()
        diff.inputImage = innerMask
        diff.backgroundImage = mask
        let edgeMask = (diff.outputImage ?? CIImage.empty()).cropped(to: canvasRect)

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
