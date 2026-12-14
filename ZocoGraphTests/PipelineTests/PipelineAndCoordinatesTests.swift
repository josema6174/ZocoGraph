import XCTest
import CoreImage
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
}
