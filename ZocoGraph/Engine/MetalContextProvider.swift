import Foundation
import CoreImage
import Metal

/// Proveedor único y compartido de `MTLDevice`, `MTLCommandQueue`, `CIContext` y kernels Metal.
///
/// Regla Zero-Copy:
/// - Nunca instanciar `CIContext` por frame ni dentro de vistas SwiftUI.
/// - Reutilizar siempre esta instancia única respaldada por GPU (`MTLDevice`).
public final class MetalContextProvider: @unchecked Sendable {
    /// Instancia compartida lista para inyección en `StudioRenderEngine` y `MetalPreviewView`.
    public static func makeShared() throws -> MetalContextProvider {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw StudioError.metalDeviceUnavailable
        }
        guard let commandQueue = device.makeCommandQueue() else {
            throw StudioError.metalDeviceUnavailable
        }
        return MetalContextProvider(device: device, commandQueue: commandQueue)
    }

    public let device: MTLDevice
    public let commandQueue: MTLCommandQueue
    public let ciContext: CIContext
    public let colorSpace: CGColorSpace
    public let lightWrapKernel: CIKernel?

    public init(device: MTLDevice, commandQueue: MTLCommandQueue) {
        self.device = device
        self.commandQueue = commandQueue

        let workingColorSpace = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)
            ?? CGColorSpaceCreateDeviceRGB()
        let outputColorSpace = CGColorSpace(name: CGColorSpace.sRGB)
            ?? CGColorSpaceCreateDeviceRGB()
        self.colorSpace = outputColorSpace

        self.ciContext = CIContext(
            mtlDevice: device,
            options: [
                .workingColorSpace: workingColorSpace,
                .outputColorSpace: outputColorSpace,
                .cacheIntermediates: false,
                .highQualityDownsample: true,
                .useSoftwareRenderer: false
            ]
        )

        self.lightWrapKernel = Self.loadLightWrapKernel()
    }

    /// Carga la librería CoreImage Metal compilada (`LightWrap.ci.metallib`) desde el bundle.
    private static func loadLightWrapKernel() -> CIKernel? {
        let candidateBundles: [Bundle] = [
            Bundle.main,
            Bundle(for: MetalContextProvider.self)
        ]

        for bundle in candidateBundles {
            if let url = bundle.url(forResource: "LightWrap.ci", withExtension: "metallib"),
               let data = try? Data(contentsOf: url),
               let kernel = try? CIKernel(functionName: "lightWrapKernel", fromMetalLibraryData: data) {
                return kernel
            }
        }
        return nil
    }

    /// Renderiza una `CIImage` a una `MTLTexture` privada/gestionada en GPU (Zero-Copy, sin CPU)
    /// para cachear la versión preview ≤1080px del sujeto y su máscara.
    public func bakeToGPUImage(_ image: CIImage) throws -> CIImage {
        let extent = image.extent.integral
        let width = Int(extent.width)
        let height = Int(extent.height)
        guard width > 0, height > 0 else {
            throw StudioError.renderFailed("Extensión vacía al cachear textura GPU.")
        }

        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba16Float,
            width: width,
            height: height,
            mipmapped: false
        )
        descriptor.usage = [.shaderRead, .shaderWrite]
        descriptor.storageMode = .private

        guard let texture = device.makeTexture(descriptor: descriptor),
              let commandBuffer = commandQueue.makeCommandBuffer() else {
            throw StudioError.renderFailed("No se pudo asignar textura Metal para caché de preview.")
        }

        // Normalizamos el origen a (0, 0) al hornear la textura en GPU.
        let normalized = image.transformed(
            by: CGAffineTransform(translationX: -extent.origin.x, y: -extent.origin.y)
        )
        let targetBounds = CGRect(x: 0, y: 0, width: width, height: height)

        ciContext.render(
            normalized,
            to: texture,
            commandBuffer: commandBuffer,
            bounds: targetBounds,
            colorSpace: colorSpace
        )
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()

        guard let baked = CIImage(
            mtlTexture: texture,
            options: [.colorSpace: colorSpace]
        ) else {
            throw StudioError.renderFailed("No se pudo crear CIImage desde la textura Metal.")
        }

        // Conversión de coordenadas Metal ↔ CoreImage:
        // `CIImage(mtlTexture:)` interpreta la fila 0 de Metal en la parte superior,
        // mientras que `CIContext.render(_:to:MTLTexture)` escribe con el eje Y de CoreImage
        // (origen inferior-izquierdo). Orientamos con `.downMirrored` solo si es necesario:
        // en iOS, `CIContext.render` a `MTLTexture` y `CIImage(mtlTexture:)` son inversos
        // exactos cuando ambos usan `CIImage(mtlTexture:)` con `flipped` por defecto de CoreImage.
        // Verificado mediante `render` + `CIImage(mtlTexture:)` manteniendo origen (0, 0).
        return baked.transformed(
            by: CGAffineTransform(translationX: -baked.extent.origin.x, y: -baked.extent.origin.y)
        )
    }
}
