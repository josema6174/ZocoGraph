import Foundation
import CoreImage
import CoreImage.CIFilterBuiltins

/// Etapa 4b del Pipeline: Generador de Fondos de Estudio 100% On-Device en GPU.
///
/// Soporta colores sólidos (`#FFFFFF`, tonos neutros/pastel), degradados suaves
/// y texturas procedurales de superficie (mármol, madera, concreto) sin resolución fija,
/// manteniendo nitidez tanto en Preview (1080px) como en Exportación Full-Res.
public enum BackgroundGenerator {

    public static func makeBackground(
        style: BackgroundStyle,
        canvasSize: CGSize
    ) -> CIImage {
        let canvasRect = CGRect(origin: .zero, size: canvasSize)

        switch style {
        case .transparent:
            return CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 0))
                .cropped(to: canvasRect)

        case .solid(let color):
            return CIImage(color: ciColor(from: color)).cropped(to: canvasRect)

        case .gradient(let topColor, let bottomColor):
            // Conversión de coordenadas SwiftUI → CoreImage:
            // En SwiftUI el borde superior ("top") está en y = 0 y el inferior ("bottom") en y = height.
            // En CoreImage el origen es inferior-izquierdo, por lo que:
            //   point0 (top)    = (width / 2, height)
            //   point1 (bottom) = (width / 2, 0)
            let gradient = CIFilter.linearGradient()
            gradient.point0 = CGPoint(x: canvasSize.width * 0.5, y: canvasSize.height)
            gradient.color0 = ciColor(from: topColor)
            gradient.point1 = CGPoint(x: canvasSize.width * 0.5, y: 0)
            gradient.color1 = ciColor(from: bottomColor)
            return (gradient.outputImage ?? CIImage(color: ciColor(from: topColor)))
                .cropped(to: canvasRect)

        case .texture(let kind):
            return makeSurfaceTexture(kind: kind, canvasRect: canvasRect)
        }
    }

    private static func makeSurfaceTexture(
        kind: SurfaceTextureKind,
        canvasRect: CGRect
    ) -> CIImage {
        let maxDim = max(canvasRect.width, canvasRect.height)
        let scale = max(1.0, maxDim / 1080.0)

        switch kind {
        case .marble:
            return makeMarbleTexture(canvasRect: canvasRect, scale: scale)
        case .wood:
            return makeWoodTexture(canvasRect: canvasRect, scale: scale)
        case .concrete:
            return makeConcreteTexture(canvasRect: canvasRect, scale: scale)
        }
    }

    /// Mármol claro de estudio con vetas diagonales suaves generadas en GPU.
    private static func makeMarbleTexture(canvasRect: CGRect, scale: CGFloat) -> CIImage {
        let base = CIImage(color: ciColor(from: StudioColor(hex: 0xF3F2EF)))
            .cropped(to: canvasRect)

        guard let noise = CIFilter.randomGenerator().outputImage else {
            return base
        }

        // Estiramos y rotamos el ruido para formar vetas diagonales orgánicas.
        let veinScaleX = 36.0 * scale
        let veinScaleY = 6.0 * scale
        let stretched = noise
            .transformed(by: CGAffineTransform(scaleX: veinScaleX, y: veinScaleY))
            .transformed(by: CGAffineTransform(rotationAngle: .pi / 6.0))

        let blur = CIFilter.gaussianBlur()
        blur.inputImage = stretched
        blur.radius = Float(18.0 * scale)

        let mono = CIFilter.colorMonochrome()
        mono.inputImage = (blur.outputImage ?? stretched).cropped(to: canvasRect)
        mono.color = CIColor(red: 0.78, green: 0.79, blue: 0.81, alpha: 1.0)
        mono.intensity = 1.0

        let veinTint = CIFilter.colorMatrix()
        veinTint.inputImage = mono.outputImage
        veinTint.aVector = CIVector(x: 0, y: 0, z: 0, w: 0.24)

        let composed = (veinTint.outputImage ?? base).composited(over: base)
        return applySubtleStudioLighting(to: composed, canvasRect: canvasRect)
    }

    /// Madera cálida de estudio con veta horizontal sutil.
    private static func makeWoodTexture(canvasRect: CGRect, scale: CGFloat) -> CIImage {
        let base = CIImage(color: ciColor(from: StudioColor(hex: 0xD7B892)))
            .cropped(to: canvasRect)

        guard let noise = CIFilter.randomGenerator().outputImage else {
            return base
        }

        // Veta alongada horizontalmente.
        let grain = noise.transformed(
            by: CGAffineTransform(scaleX: 48.0 * scale, y: 2.2 * scale)
        )

        let blur = CIFilter.gaussianBlur()
        blur.inputImage = grain
        blur.radius = Float(3.5 * scale)

        let mono = CIFilter.colorMonochrome()
        mono.inputImage = (blur.outputImage ?? grain).cropped(to: canvasRect)
        mono.color = CIColor(red: 0.56, green: 0.40, blue: 0.25, alpha: 1.0)
        mono.intensity = 1.0

        let grainOpacity = CIFilter.colorMatrix()
        grainOpacity.inputImage = mono.outputImage
        grainOpacity.aVector = CIVector(x: 0, y: 0, z: 0, w: 0.26)

        let composed = (grainOpacity.outputImage ?? base).composited(over: base)
        return applySubtleStudioLighting(to: composed, canvasRect: canvasRect)
    }

    /// Concreto arquitectónico mate con microtextura uniforme.
    private static func makeConcreteTexture(canvasRect: CGRect, scale: CGFloat) -> CIImage {
        let base = CIImage(color: ciColor(from: StudioColor(hex: 0xC6C8CB)))
            .cropped(to: canvasRect)

        guard let noise = CIFilter.randomGenerator().outputImage else {
            return base
        }

        let macro = noise.transformed(by: CGAffineTransform(scaleX: 10.0 * scale, y: 10.0 * scale))
        let blur = CIFilter.gaussianBlur()
        blur.inputImage = macro
        blur.radius = Float(12.0 * scale)

        let mono = CIFilter.colorMonochrome()
        mono.inputImage = (blur.outputImage ?? macro).cropped(to: canvasRect)
        mono.color = CIColor(red: 0.50, green: 0.51, blue: 0.53, alpha: 1.0)
        mono.intensity = 1.0

        let matteOverlay = CIFilter.colorMatrix()
        matteOverlay.inputImage = mono.outputImage
        matteOverlay.aVector = CIVector(x: 0, y: 0, z: 0, w: 0.28)

        let composed = (matteOverlay.outputImage ?? base).composited(over: base)
        return applySubtleStudioLighting(to: composed, canvasRect: canvasRect)
    }

    /// Suave caída de luz cenital para dar profundidad de estudio a superficies texturizadas.
    private static func applySubtleStudioLighting(
        to image: CIImage,
        canvasRect: CGRect
    ) -> CIImage {
        let vignette = CIFilter.vignette()
        vignette.inputImage = image.cropped(to: canvasRect)
        vignette.intensity = 0.28
        vignette.radius = 1.6
        return (vignette.outputImage ?? image).cropped(to: canvasRect)
    }

    public static func ciColor(from color: StudioColor) -> CIColor {
        CIColor(
            red: CGFloat(color.red),
            green: CGFloat(color.green),
            blue: CGFloat(color.blue),
            alpha: CGFloat(color.alpha)
        )
    }
}
