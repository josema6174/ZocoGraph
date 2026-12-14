import XCTest
@testable import ZocoGraph

@MainActor
final class StudioViewModelTests: XCTestCase {

    func testInvalidImageDataProducesRecoverableError() async throws {
        let provider = try MetalContextProvider.makeShared()
        let engine = StudioRenderEngine(metalProvider: provider)
        let viewModel = StudioViewModel(renderEngine: engine)

        await viewModel.loadProductImage(data: Data([0x00, 0x01, 0x02]))

        XCTAssertEqual(viewModel.activeError, .invalidImageData)
        XCTAssertFalse(viewModel.isSegmenting)

        viewModel.dismissError()
        XCTAssertNil(viewModel.activeError)
    }

    func testDragOffsetClampsAndResetRestoresDefaults() throws {
        let provider = try MetalContextProvider.makeShared()
        let engine = StudioRenderEngine(metalProvider: provider)
        let viewModel = StudioViewModel(renderEngine: engine)

        viewModel.applyNormalizedDrag(deltaX: 2.0, deltaY: -2.0)
        XCTAssertEqual(viewModel.parameters.framing.normalizedOffsetX, 0.5, accuracy: 0.0001)
        XCTAssertEqual(viewModel.parameters.framing.normalizedOffsetY, -0.5, accuracy: 0.0001)

        viewModel.parameters.framing.aspectRatio = .story
        viewModel.resetFraming()
        XCTAssertEqual(viewModel.parameters.framing.aspectRatio, .story)
        XCTAssertEqual(viewModel.parameters.framing.normalizedOffsetX, 0.0, accuracy: 0.0001)

        viewModel.resetAllParameters()
        XCTAssertEqual(viewModel.parameters, .default)
    }

    func testJPEGExportConfigurationDisablesTransparency() {
        let config = ExportConfiguration(format: .jpeg, transparentBackground: true, jpegQuality: 0.95)
        XCTAssertFalse(config.transparentBackground)
        XCTAssertEqual(config.jpegQuality, 0.95, accuracy: 0.0001)
    }
}
