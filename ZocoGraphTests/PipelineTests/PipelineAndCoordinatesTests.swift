import XCTest
import CoreImage
import ImageIO
import UniformTypeIdentifiers
@testable import ZocoGraph

final class PipelineAndCoordinatesTests: XCTestCase {

    func testOrientationNormalizerRotatesAndNormalizesOrigin() throws {
        // Imagen horizontal 400x200 con metadato EXIF `.right` (rotación 90° CW -> 200x400)
        let raw = CIImage(color: .red).cropped(to: CGRect(x: 10, y: 20, width: 400, height: 200))
        let normalized = try OrientationNormalizer.normalize(ciImage: raw, orientation: .right)

        XCTAssertEqual(normalized.pixelSize.width, 200, accuracy: 0.5)
        XCTAssertEqual(normalized.pixelSize.height, 400, accuracy: 0.5)
        XCTAssertEqual(normalized.image.extent.origin.x, 0, accuracy: 0.5)
        XCTAssertEqual(normalized.image.extent.origin.y, 0, accuracy: 0.5)
    }

    func testAspectRatioPresetsStayWithinPreviewLimit() {
        for preset in AspectRatioPreset.allCases {
            let size = preset.canvasSize(maxDimension: StudioRenderEngine.previewMaxDimension)
            XCTAssertLessThanOrEqual(max(size.width, size.height), 1080.0)
            XCTAssertGreaterThan(size.width, 0)
            XCTAssertGreaterThan(size.height, 0)
            XCTAssertEqual(size.width / size.height, preset.ratio, accuracy: 0.02)
        }
    }

    func testSwiftUIYOffsetConvertsToCoreImageYCoordinate() throws {
        let provider = try MetalContextProvider.makeShared()
        let engine = StudioRenderEngine(metalProvider: provider)

        let sourceSize = CGSize(width: 1000, height: 1000)
        let subjectBounds = CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
        let canvasSize = CGSize(width: 1080, height: 1080)

        let neutral = engine.computeSubjectPlacement(
            sourceSize: sourceSize,
            normalizedSubjectBounds: subjectBounds,
            canvasSize: canvasSize,
            framing: FramingParameters(aspectRatio: .square, scale: 1.0, margin: 0.1, normalizedOffsetX: 0, normalizedOffsetY: 0)
        )

        // Un desplazamiento positivo en SwiftUI (+Y hacia abajo) debe disminuir minY en CoreImage (+Y hacia arriba).
        let shiftedDown = engine.computeSubjectPlacement(
            sourceSize: sourceSize,
            normalizedSubjectBounds: subjectBounds,
            canvasSize: canvasSize,
            framing: FramingParameters(aspectRatio: .square, scale: 1.0, margin: 0.1, normalizedOffsetX: 0, normalizedOffsetY: 0.15)
        )

        XCTAssertLessThan(shiftedDown.subjectFrameInCanvas.minY, neutral.subjectFrameInCanvas.minY)
    }

    func testDualResolutionPreviewVsFullResExport() async throws {
        let provider = try MetalContextProvider.makeShared()
        let engine = StudioRenderEngine(metalProvider: provider)

        // Imagen sintética 2400x1800 y máscara centrada
        let fullRect = CGRect(x: 0, y: 0, width: 2400, height: 1800)
        let subject = CIImage(color: CIColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1.0))
            .cropped(to: fullRect)

        let maskBox = CGRect(x: 600, y: 300, width: 1200, height: 1200)
        let whiteBox = CIImage(color: .white).cropped(to: maskBox)
        let blackBG = CIImage(color: .black).cropped(to: fullRect)
        let mask = whiteBox.composited(over: blackBG).cropped(to: fullRect)

        let loaded = try await engine.loadPresegmented(subjectImage: subject, rawMask: mask)

        XCTAssertEqual(loaded.originalPixelSize.width, 2400, accuracy: 1.0)
        XCTAssertLessThanOrEqual(max(loaded.previewPixelSize.width, loaded.previewPixelSize.height), 1080.0)

        let preview = try await engine.renderPreview(parameters: .default)
        XCTAssertLessThanOrEqual(max(preview.extent.width, preview.extent.height), 1080.0)

        let pngArtifact = try await engine.exportFullResolution(
            parameters: .default,
            configuration: ExportConfiguration(format: .png, transparentBackground: true)
        )
        XCTAssertEqual(max(pngArtifact.pixelSize.width, pngArtifact.pixelSize.height), 2400.0, accuracy: 2.0)
        XCTAssertGreaterThan(pngArtifact.byteCount, 0)
        try? FileManager.default.removeItem(at: pngArtifact.fileURL)

        let jpegArtifact = try await engine.exportFullResolution(
            parameters: .default,
            configuration: ExportConfiguration(format: .jpeg, transparentBackground: false, jpegQuality: 0.92)
        )
        XCTAssertEqual(max(jpegArtifact.pixelSize.width, jpegArtifact.pixelSize.height), 2400.0, accuracy: 2.0)
        XCTAssertGreaterThan(jpegArtifact.byteCount, 0)
        try? FileManager.default.removeItem(at: jpegArtifact.fileURL)
    }

    func testBakeToGPUImagePreservesCoreImageVerticalOrientation() throws {
        let provider = try MetalContextProvider.makeShared()

        // Parte superior (y = 50...100 en CoreImage) roja; parte inferior (y = 0...50) azul.
        let topRed = CIImage(color: CIColor(red: 1, green: 0, blue: 0, alpha: 1))
            .cropped(to: CGRect(x: 0, y: 50, width: 100, height: 50))
        let bottomBlue = CIImage(color: CIColor(red: 0, green: 0, blue: 1, alpha: 1))
            .cropped(to: CGRect(x: 0, y: 0, width: 100, height: 50))
        let original = topRed.composited(over: bottomBlue).cropped(to: CGRect(x: 0, y: 0, width: 100, height: 100))

        let baked = try provider.bakeToGPUImage(original)

        var topPixel = [UInt8](repeating: 0, count: 4)
        provider.ciContext.render(
            baked,
            toBitmap: &topPixel,
            rowBytes: 4,
            bounds: CGRect(x: 50, y: 75, width: 1, height: 1),
            format: .RGBA8,
            colorSpace: provider.colorSpace
        )

        var bottomPixel = [UInt8](repeating: 0, count: 4)
        provider.ciContext.render(
            baked,
            toBitmap: &bottomPixel,
            rowBytes: 4,
            bounds: CGRect(x: 50, y: 25, width: 1, height: 1),
            format: .RGBA8,
            colorSpace: provider.colorSpace
        )

        XCTAssertGreaterThan(topPixel[0], 200, "La mitad superior en CoreImage debe seguir siendo roja tras bakeToGPUImage.")
        XCTAssertGreaterThan(bottomPixel[2], 200, "La mitad inferior en CoreImage debe seguir siendo azul tras bakeToGPUImage.")
    }

    func testEXIFOrientation6InRealJPEGDataNormalizesUpright() throws {
        let provider = try MetalContextProvider.makeShared()

        // Sensor horizontal 400x200: mitad izquierda ROJA, mitad derecha AZUL.
        // Con EXIF orientación 6 (.right = 90° CW, foto vertical típica del iPhone),
        // al normalizar debe medir 200x400 con mitad SUPERIOR roja y mitad INFERIOR azul.
        let leftRed = CIImage(color: CIColor(red: 1, green: 0, blue: 0, alpha: 1))
            .cropped(to: CGRect(x: 0, y: 0, width: 200, height: 200))
        let rightBlue = CIImage(color: CIColor(red: 0, green: 0, blue: 1, alpha: 1))
            .cropped(to: CGRect(x: 200, y: 0, width: 200, height: 200))
        let rawLandscape = leftRed.composited(over: rightBlue)
            .cropped(to: CGRect(x: 0, y: 0, width: 400, height: 200))

        guard let cgImage = provider.ciContext.createCGImage(rawLandscape, from: rawLandscape.extent) else {
            XCTFail("No se pudo crear CGImage de prueba.")
            return
        }

        let mutableData = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            mutableData,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            XCTFail("No se pudo crear destino JPEG.")
            return
        }

        let properties: [CFString: Any] = [
            kCGImagePropertyOrientation: NSNumber(value: CGImagePropertyOrientation.right.rawValue),
            kCGImageDestinationLossyCompressionQuality: 0.95
        ]
        CGImageDestinationAddImage(destination, cgImage, properties as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))

        let normalized = try OrientationNormalizer.normalize(imageData: mutableData as Data)

        XCTAssertEqual(normalized.originalOrientation, .right)
        XCTAssertEqual(normalized.pixelSize.width, 200, accuracy: 1.0)
        XCTAssertEqual(normalized.pixelSize.height, 400, accuracy: 1.0)
        XCTAssertEqual(normalized.image.extent.origin.x, 0, accuracy: 0.5)
        XCTAssertEqual(normalized.image.extent.origin.y, 0, accuracy: 0.5)

        // Verificar en coordenadas CoreImage: arriba (y = 320) = ROJO, abajo (y = 80) = AZUL.
        var topPixel = [UInt8](repeating: 0, count: 4)
        provider.ciContext.render(
            normalized.image,
            toBitmap: &topPixel,
            rowBytes: 4,
            bounds: CGRect(x: 100, y: 320, width: 1, height: 1),
            format: .RGBA8,
            colorSpace: provider.colorSpace
        )

        var bottomPixel = [UInt8](repeating: 0, count: 4)
        provider.ciContext.render(
            normalized.image,
            toBitmap: &bottomPixel,
            rowBytes: 4,
            bounds: CGRect(x: 100, y: 80, width: 1, height: 1),
            format: .RGBA8,
            colorSpace: provider.colorSpace
        )

        XCTAssertGreaterThan(topPixel[0], 180, "Tras normalizar EXIF 6, la parte superior debe ser roja.")
        XCTAssertGreaterThan(bottomPixel[2], 180, "Tras normalizar EXIF 6, la parte inferior debe ser azul.")
    }

    func testTintedMultiplyShadowPreservesWarmHueAndDoesNotDirtyCorners() throws {
        let provider = try MetalContextProvider.makeShared()
        let tint = ShadowComposer.deriveShadowTint(from: .softSand, isContact: true)

        // Sobre fondo arena cálido (#E8DFD5), el tinte de sombra debe ser cálido (R > B), no gris azulado.
        XCTAssertGreaterThan(tint.red, tint.blue)
        XCTAssertLessThan(tint.red, 0.30)

        let canvasRect = CGRect(x: 0, y: 0, width: 400, height: 400)
        let bg = BackgroundGenerator.makeBackground(style: .solid(.softSand), canvasSize: canvasRect.size)
        let subjectRect = CGRect(x: 120, y: 100, width: 160, height: 200)
        let mask = CIImage(color: .white).cropped(to: subjectRect)
            .composited(over: CIImage(color: .black).cropped(to: canvasRect))
            .cropped(to: canvasRect)

        let shadowed = ShadowComposer.applyStudioShadows(
            over: bg,
            positionedMask: mask,
            subjectFrameInCanvas: subjectRect,
            backgroundStyle: .solid(.softSand),
            contactParameters: ContactShadowParameters(isEnabled: true, opacity: 0.72, verticalCompression: 0.18, blurRadius: 8),
            castParameters: CastShadowParameters(isEnabled: true, lightAngleDegrees: 40, distance: 0.4, blurRadius: 24, opacity: 0.25),
            resolutionScale: 400.0 / 1080.0,
            canvasRect: canvasRect
        )

        var cornerPx = [UInt8](repeating: 0, count: 4)
        provider.ciContext.render(
            shadowed,
            toBitmap: &cornerPx,
            rowBytes: 4,
            bounds: CGRect(x: 10, y: 380, width: 1, height: 1),
            format: .RGBA8,
            colorSpace: provider.colorSpace
        )

        var baseShadowPx = [UInt8](repeating: 0, count: 4)
        provider.ciContext.render(
            shadowed,
            toBitmap: &baseShadowPx,
            rowBytes: 4,
            bounds: CGRect(x: 200, y: 98, width: 1, height: 1),
            format: .RGBA8,
            colorSpace: provider.colorSpace
        )

        // Esquina lejana intacta (#E8DFD5 ≈ 232, 223, 213) y sombra bajo la base más oscura y cálida (R >= B).
        XCTAssertGreaterThan(cornerPx[0], 220)
        XCTAssertLessThan(baseShadowPx[0], cornerPx[0] - 20, "Debe existir oscurecimiento visible bajo la base.")
        XCTAssertGreaterThanOrEqual(baseShadowPx[0], baseShadowPx[2], "La sombra multiplicada sobre arena debe conservar calidez.")
    }

    func testWarmTemperatureHarmonizationWarmsNeutralProduct() async throws {
        let provider = try MetalContextProvider.makeShared()
        let engine = StudioRenderEngine(metalProvider: provider)

        let rect = CGRect(x: 0, y: 0, width: 400, height: 400)
        let neutralGray = CIImage(color: CIColor(red: 0.55, green: 0.55, blue: 0.55, alpha: 1.0))
            .cropped(to: rect)
        let fullMask = CIImage(color: .white).cropped(to: CGRect(x: 60, y: 60, width: 280, height: 280))
            .composited(over: CIImage(color: .black).cropped(to: rect))
            .cropped(to: rect)

        _ = try await engine.loadPresegmented(subjectImage: neutralGray, rawMask: fullMask)

        var warmParams = StudioParameters.default
        warmParams.background = .solid(.softSand)
        warmParams.lighting.temperatureShift = 800.0

        let rendered = try await engine.renderPreview(parameters: warmParams)

        var centerPx = [UInt8](repeating: 0, count: 4)
        provider.ciContext.render(
            rendered,
            toBitmap: &centerPx,
            rowBytes: 4,
            bounds: CGRect(x: rendered.extent.midX, y: rendered.extent.midY, width: 1, height: 1),
            format: .RGBA8,
            colorSpace: provider.colorSpace
        )

        XCTAssertGreaterThan(centerPx[0], centerPx[2], "Un desplazamiento de temperatura cálido debe producir R > B.")
    }

    func testMaskRefinementRemovesLowAlphaHazeAndKeepsInteriorOpaque() throws {
        let provider = try MetalContextProvider.makeShared()
        let rect = CGRect(x: 0, y: 0, width: 300, height: 300)

        let interior = CIImage(color: .white).cropped(to: CGRect(x: 80, y: 80, width: 140, height: 140))
        let lowHaze = CIImage(color: CIColor(red: 0.10, green: 0.10, blue: 0.10, alpha: 1.0)).cropped(to: rect)
        let rawMask = interior.composited(over: lowHaze).cropped(to: rect)
        let guide = CIImage(color: .gray).cropped(to: rect)

        let refined = MaskRefinementFilter.refine(
            rawMask: rawMask,
            guideImage: guide,
            erosionRadiusPx: 1.5,
            resolutionScale: 1.0
        )

        var hazePx = [UInt8](repeating: 0, count: 4)
        provider.ciContext.render(
            refined,
            toBitmap: &hazePx,
            rowBytes: 4,
            bounds: CGRect(x: 15, y: 15, width: 1, height: 1),
            format: .RGBA8,
            colorSpace: provider.colorSpace
        )

        var centerPx = [UInt8](repeating: 0, count: 4)
        provider.ciContext.render(
            refined,
            toBitmap: &centerPx,
            rowBytes: 4,
            bounds: CGRect(x: 150, y: 150, width: 1, height: 1),
            format: .RGBA8,
            colorSpace: provider.colorSpace
        )

        XCTAssertEqual(hazePx[0], 0, "La neblina residual < 15% debe limpiarse a 0.")
        XCTAssertGreaterThanOrEqual(centerPx[0], 245, "El interior del producto debe mantenerse totalmente opaco.")
    }

    func testPrimaryInstanceSelectionPrefersCenteredSubjectOverBorderClutter() {
        let metrics = [
            ForegroundInstanceMetrics(instanceID: 1, areaFraction: 0.14, centroidX: 0.84, centroidY: 0.90, touchesBorder: true),
            ForegroundInstanceMetrics(instanceID: 2, areaFraction: 0.07, centroidX: 0.44, centroidY: 0.46, touchesBorder: false),
            ForegroundInstanceMetrics(instanceID: 3, areaFraction: 0.11, centroidX: 0.52, centroidY: 0.95, touchesBorder: true)
        ]

        let selected = SegmentationService.selectPrimaryInstance(from: metrics)
        XCTAssertEqual(selected, 2, "Debe elegirse el producto principal centrado y descartar vasos/platos cortados en el borde.")
    }

    func testAutoCenteringCentersOffCenterElongatedSubjectWithBalancedMargins() async throws {
        let provider = try MetalContextProvider.makeShared()
        let engine = StudioRenderEngine(metalProvider: provider)

        // Simulamos un objeto alargado (cuchara) descentrado abajo a la izquierda en una foto 1000x1000.
        let fullRect = CGRect(x: 0, y: 0, width: 1000, height: 1000)
        let spoonRect = CGRect(x: 80, y: 60, width: 120, height: 420)
        let subject = CIImage(color: CIColor(red: 0.2, green: 0.2, blue: 0.2, alpha: 1.0)).cropped(to: fullRect)
        let mask = CIImage(color: .white).cropped(to: spoonRect)
            .composited(over: CIImage(color: .black).cropped(to: fullRect))
            .cropped(to: fullRect)

        _ = try await engine.loadPresegmented(subjectImage: subject, rawMask: mask)

        let bounds = MaskRefinementFilter.computeNormalizedSubjectBounds(mask: mask, context: provider.ciContext)
        let canvasSize = CGSize(width: 1080, height: 1080)
        let (_, frameInCanvas) = engine.computeSubjectPlacement(
            sourceSize: fullRect.size,
            normalizedSubjectBounds: bounds,
            canvasSize: canvasSize,
            framing: FramingParameters()
        )

        // El producto debe quedar centrado geométricamente y ocupar ~64% del lado mayor (18% margen por lado).
        XCTAssertEqual(frameInCanvas.midX, canvasSize.width * 0.5, accuracy: 2.0)
        XCTAssertEqual(frameInCanvas.midY, canvasSize.height * 0.5, accuracy: 2.0)
        XCTAssertEqual(frameInCanvas.height / canvasSize.height, 0.64, accuracy: 0.05)
    }

    func testWhitePorcelainStaysBrightAndNeutralOnWarmIvoryBackground() async throws {
        let provider = try MetalContextProvider.makeShared()
        let engine = StudioRenderEngine(metalProvider: provider)

        let rect = CGRect(x: 0, y: 0, width: 400, height: 400)
        let whitePorcelain = CIImage(color: CIColor(red: 0.94, green: 0.94, blue: 0.94, alpha: 1.0))
            .cropped(to: rect)
        let mask = CIImage(color: .white).cropped(to: CGRect(x: 80, y: 80, width: 240, height: 240))
            .composited(over: CIImage(color: .black).cropped(to: rect))
            .cropped(to: rect)

        _ = try await engine.loadPresegmented(subjectImage: whitePorcelain, rawMask: mask)

        var params = StudioParameters.default
        params.background = .solid(.warmIvory)

        let rendered = try await engine.renderPreview(parameters: params)

        var centerPx = [UInt8](repeating: 0, count: 4)
        provider.ciContext.render(
            rendered,
            toBitmap: &centerPx,
            rowBytes: 4,
            bounds: CGRect(x: rendered.extent.midX, y: rendered.extent.midY, width: 1, height: 1),
            format: .RGBA8,
            colorSpace: provider.colorSpace
        )

        XCTAssertGreaterThanOrEqual(centerPx[0], 235, "La porcelana blanca debe permanecer luminosa.")
        XCTAssertLessThanOrEqual(abs(Int(centerPx[0]) - Int(centerPx[2])), 12, "La porcelana blanca no debe amarillearse en exceso.")
    }

    func testConnectedComponentsSeparatesSameVisionIDClutterAndSelectsSpoon() {
        let width = 120
        let height = 120
        var bytes = [UInt8](repeating: 0, count: width * height)

        // Todos los objetos comparten el MISMO ID de Vision (1), tal como ocurre a veces en escenas de mesa:
        // 1. Plato cortado arriba-izquierda (toca borde)
        for r in 0..<22 {
            for c in 0..<32 {
                bytes[r * width + c] = 1
            }
        }
        // 2. Vaso cortado arriba-derecha (toca borde)
        for r in 0..<26 {
            for c in 84..<120 {
                bytes[r * width + c] = 1
            }
        }
        // 3. Cuchara centrada (no toca borde)
        for r in 36..<92 {
            for c in 52..<68 {
                bytes[r * width + c] = 1
            }
        }

        let map: ConnectedComponentsMap? = bytes.withUnsafeBufferPointer { ptr in
            guard let base = ptr.baseAddress else { return nil }
            return SegmentationService.labelConnectedComponents(
                maskBytes: base,
                width: width,
                height: height,
                bytesPerRow: width,
                validVisionInstances: IndexSet(integer: 1)
            )
        }

        XCTAssertEqual(map?.metrics.count, 3, "Debe separar los 3 objetos desconectados aunque compartan Vision ID = 1.")

        let primaryID = SegmentationService.selectPrimaryInstance(from: map?.metrics ?? [])
        let selectedMetric = map?.metrics.first { $0.instanceID == primaryID }
        XCTAssertNotNil(selectedMetric)
        XCTAssertEqual(selectedMetric?.touchesBorder, false, "El objeto elegido debe ser la cuchara centrada sin tocar bordes.")
        XCTAssertEqual(selectedMetric?.centroidX ?? 0, 0.5, accuracy: 0.08)
    }

    func testContactShadowDoesNotLeakHorizontalBarOutsideProduct() throws {
        let provider = try MetalContextProvider.makeShared()
        let canvasRect = CGRect(x: 0, y: 0, width: 400, height: 400)
        let whiteBG = BackgroundGenerator.makeBackground(style: .solid(.pureWhite), canvasSize: canvasRect.size)

        // Producto estrecho centrado en x = [160, 240], y = [100, 320]
        let subjectRect = CGRect(x: 160, y: 100, width: 80, height: 220)
        let productMask = CIImage(color: .white).cropped(to: subjectRect)
            .composited(over: CIImage(color: .clear))

        let rendered = ShadowComposer.applyStudioShadows(
            over: whiteBG,
            positionedMask: productMask,
            subjectFrameInCanvas: subjectRect,
            backgroundStyle: .solid(.pureWhite),
            contactParameters: ContactShadowParameters(isEnabled: true, opacity: 0.65, verticalCompression: 0.18, blurRadius: 20),
            castParameters: CastShadowParameters(isEnabled: true, lightAngleDegrees: 42, distance: 0.36, blurRadius: 36, opacity: 0.22),
            resolutionScale: 400.0 / 1080.0,
            canvasRect: canvasRect
        )

        // Muestreamos a lo largo del borde derecho lejano (x = 385): debe seguir siendo blanco puro (sin barra horizontal).
        for sampleY in [20, 60, 100, 130, 180, 260] {
            var px = [UInt8](repeating: 0, count: 4)
            provider.ciContext.render(
                rendered,
                toBitmap: &px,
                rowBytes: 4,
                bounds: CGRect(x: 385, y: sampleY, width: 1, height: 1),
                format: .RGBA8,
                colorSpace: provider.colorSpace
            )
            XCTAssertGreaterThanOrEqual(px[0], 252, "Fuga de sombra/barra horizontal detectada en borde derecho y=\(sampleY): R=\(px[0]).")
        }
    }
}
