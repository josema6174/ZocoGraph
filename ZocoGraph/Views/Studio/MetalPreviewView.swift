import SwiftUI
import MetalKit
import CoreImage

/// Vista GPU de alto rendimiento (60 FPS, Zero-Copy) respaldada por `MTKView`.
///
/// Dibuja la `CIImage` compuesta directamente en la textura Metal del drawable usando
/// la instancia única compartida de `CIContext` (`MetalContextProvider`), sin crear
/// nunca un `UIImage` ni copiar buffers a CPU durante la edición interactiva.
public struct MetalPreviewView: UIViewRepresentable {
    public let ciImage: CIImage?
    public let metalProvider: MetalContextProvider

    public init(ciImage: CIImage?, metalProvider: MetalContextProvider) {
        self.ciImage = ciImage
        self.metalProvider = metalProvider
    }

    public final class Coordinator: NSObject, MTKViewDelegate {
        private let metalProvider: MetalContextProvider
        var currentImage: CIImage?

        init(metalProvider: MetalContextProvider) {
            self.metalProvider = metalProvider
        }

        public func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
            view.setNeedsDisplay()
        }

        public func draw(in view: MTKView) {
            guard let image = currentImage,
                  !image.extent.isEmpty,
                  let drawable = view.currentDrawable,
                  let commandBuffer = metalProvider.commandQueue.makeCommandBuffer() else {
                return
            }

            let drawableSize = view.drawableSize
            guard drawableSize.width > 0, drawableSize.height > 0 else { return }

            // Limpiamos el drawable a transparente antes de renderizar para soportar
            // vista previa de fondo transparente sobre el patrón ajedrezado de SwiftUI.
            if let passDescriptor = view.currentRenderPassDescriptor {
                passDescriptor.colorAttachments[0].loadAction = .clear
                passDescriptor.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
                if let clearEncoder = commandBuffer.makeRenderCommandEncoder(descriptor: passDescriptor) {
                    clearEncoder.endEncoding()
                }
            }

            // Escalado aspect-fit y centrado en coordenadas CoreImage (origen inferior-izquierdo).
            // `CIContext.render(_:to:MTLTexture:bounds:)` proyecta el rectángulo `bounds`
            // (de (0,0) a drawableSize) directamente sobre el drawable Metal con la orientación
            // visual correcta en pantalla.
            let imageExtent = image.extent
            let scaleX = drawableSize.width / imageExtent.width
            let scaleY = drawableSize.height / imageExtent.height
            let fitScale = min(scaleX, scaleY)

            let scaledW = imageExtent.width * fitScale
            let scaledH = imageExtent.height * fitScale
            let offsetX = (drawableSize.width - scaledW) * 0.5
            let offsetY = (drawableSize.height - scaledH) * 0.5

            let fittedImage = image
                .transformed(by: CGAffineTransform(translationX: -imageExtent.origin.x, y: -imageExtent.origin.y))
                .transformed(by: CGAffineTransform(scaleX: fitScale, y: fitScale))
                .transformed(by: CGAffineTransform(translationX: offsetX, y: offsetY))

            let destinationBounds = CGRect(origin: .zero, size: drawableSize)

            metalProvider.ciContext.render(
                fittedImage,
                to: drawable.texture,
                commandBuffer: commandBuffer,
                bounds: destinationBounds,
                colorSpace: metalProvider.colorSpace
            )

            commandBuffer.present(drawable)
            commandBuffer.commit()
        }
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(metalProvider: metalProvider)
    }

    public func makeUIView(context: Context) -> MTKView {
        let mtkView = MTKView(frame: .zero, device: metalProvider.device)
        mtkView.delegate = context.coordinator
        mtkView.framebufferOnly = false
        mtkView.isPaused = true
        mtkView.enableSetNeedsDisplay = true
        mtkView.colorPixelFormat = .bgra8Unorm
        mtkView.clearColor = MTLClearColorMake(0, 0, 0, 0)
        mtkView.isOpaque = false
        mtkView.backgroundColor = .clear
        return mtkView
    }

    public func updateUIView(_ uiView: MTKView, context: Context) {
        context.coordinator.currentImage = ciImage
        uiView.setNeedsDisplay()
    }
}
