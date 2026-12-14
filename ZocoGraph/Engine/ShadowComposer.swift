import Foundation
import CoreImage
import CoreImage.CIFilterBuiltins

/// Etapa 4a del Pipeline: Composición de Sombras Realistas en GPU (CoreImage).
///
/// Implementa:
/// 1. **Sombra de Contacto (*Contact Shadow*):** Compresión vertical (15%–25%) anclada
///    a la base inferior del producto, desenfoque corto y opacidad alta (60%–80%).
/// 2. **Sombra Proyectada (*Cast Shadow*):** Duplicado de la máscara transformado por
///    cizalladura/perspectiva afín según el vector de luz del usuario, tintado y con
///    desenfoque gaussiano amplio y opacidad baja (15%–30%).
public enum ShadowComposer {

    /// Genera la capa de sombra de contacto en coordenadas CoreImage.
    ///
    /// Sistema de coordenadas:
    /// - En CoreImage el eje Y crece hacia arriba, por lo que la base del producto
    ///   está en `subjectFrameInCanvas.minY` (NO en `maxY`).
    /// - Toda la compresión vertical se ancla exactamente en `baseY = subjectFrameInCanvas.minY`
    ///   para que la sombra nazca debajo de la base del objeto y lo ancle a la superficie.
    public static func makeContactShadow(
        positionedMask: CIImage,
        subjectFrameInCanvas: CGRect,
        parameters: ContactShadowParameters,
        resolutionScale: Double,
        canvasRect: CGRect
    ) -> CIImage? {
        guard parameters.isEnabled, parameters.opacity > 0.001 else {
            return nil
        }

        let baseY = subjectFrameInCanvas.minY
        let subjectHeight = max(subjectFrameInCanvas.height, 1.0)

        // Aislamos la zona inferior del producto (aprox. 35% inferior) con un degradado suave
        // para que la parte superior del producto no proyecte una sombra de contacto irreal.
        let baseBandTopY = baseY + subjectHeight * 0.35
        let baseGradient = CIFilter.linearGradient()
        baseGradient.point0 = CGPoint(x: subjectFrameInCanvas.midX, y: baseY)
        baseGradient.color0 = CIColor(red: 1, green: 1, blue: 1, alpha: 1)
        baseGradient.point1 = CGPoint(x: subjectFrameInCanvas.midX, y: baseBandTopY)
        baseGradient.color1 = CIColor(red: 0, green: 0, blue: 0, alpha: 0)

        let baseWeight = (baseGradient.outputImage ?? CIImage(color: .white))
            .cropped(to: canvasRect)

        // Multiplicamos la máscara por el peso de la zona inferior.
        let weightedMaskFilter = CIFilter.multiplyCompositing()
        weightedMaskFilter.inputImage = positionedMask
        weightedMaskFilter.backgroundImage = baseWeight
        let baseMask = weightedMaskFilter.outputImage ?? positionedMask

        // Centramos el leve escalado horizontal en `midX` y anclamos la compresión Y
        // en `baseY` (CoreImage minY = base inferior) con un leve descenso de 2 px de referencia.
        let compressionY = CGFloat(parameters.verticalCompression)
        let verticalDrop = CGFloat(2.0 * resolutionScale)

        let centeredTransform = CGAffineTransform(translationX: -subjectFrameInCanvas.midX, y: -baseY)
            .concatenating(CGAffineTransform(scaleX: 0.96, y: compressionY))
            .concatenating(CGAffineTransform(translationX: subjectFrameInCanvas.midX, y: baseY - verticalDrop))

        let squashedMask = baseMask.transformed(by: centeredTransform)

        // Convertimos la luminancia de la máscara en alfa negro con opacidad de contacto.
        let tintedShadow = tintMaskToShadow(
            mask: squashedMask,
            opacity: parameters.opacity,
            shadowTint: StudioColor(red: 0.05, green: 0.05, blue: 0.07, alpha: 1.0)
        )

        // Desenfoque gaussiano corto proporcional a la resolución del lienzo.
        let blur = CIFilter.gaussianBlur()
        blur.inputImage = tintedShadow
        blur.radius = Float(max(1.0, parameters.blurRadius * resolutionScale))

        return (blur.outputImage ?? tintedShadow).cropped(to: canvasRect)
    }

    /// Genera la capa de sombra proyectada direccional en coordenadas CoreImage.
    ///
    /// Conversión de coordenadas SwiftUI/UIKit → CoreImage:
    /// - El ángulo `lightAngleDegrees` define la dirección hacia la que cae la sombra en la UI:
    ///   - `0°`  = derecha (`+X`, `0`)
    ///   - `90°` = abajo en SwiftUI (`+Y` en UIKit/SwiftUI → **`-Y` en CoreImage**)
    /// - Por ello el vector direccional en CoreImage es:
    ///   `ciDirX = cos(radians)`, `ciDirY = -sin(radians)`.
    /// - La transformación se ancla en `baseY = subjectFrameInCanvas.minY` (base inferior en CoreImage).
    public static func makeCastShadow(
        positionedMask: CIImage,
        subjectFrameInCanvas: CGRect,
        parameters: CastShadowParameters,
        resolutionScale: Double,
        canvasRect: CGRect
    ) -> CIImage? {
        guard parameters.isEnabled, parameters.opacity > 0.001 else {
            return nil
        }

        let radians = parameters.lightAngleDegrees * .pi / 180.0

        // Conversión explícita UIKit/SwiftUI (+Y abajo) → CoreImage (+Y arriba):
        // Invertimos el signo de sin(radians) para que 90° proyecte hacia abajo en pantalla.
        let ciDirX = cos(radians)
        let ciDirY = -sin(radians)

        let baseY = subjectFrameInCanvas.minY
        let anchorX = subjectFrameInCanvas.midX

        // Cizalladura horizontal proporcional a la componente X del vector de luz y la distancia.
        let shearX = CGFloat(ciDirX * (0.25 + parameters.distance * 0.85))
        // Compresión vertical de perspectiva de suelo (más plana cuanto mayor la distancia).
        let scaleY = CGFloat(max(0.28, 0.58 - parameters.distance * 0.24))

        // Desplazamiento sutil de la sombra siguiendo el vector de luz en CoreImage.
        let maxShift = min(canvasRect.width, canvasRect.height) * 0.06
        let offsetX = CGFloat(ciDirX * parameters.distance) * maxShift
        let offsetY = CGFloat(ciDirY * parameters.distance) * maxShift * 0.6

        // Matriz afín anclada en la base del producto `(anchorX, baseY)`:
        // 1. Trasladar base al origen
        // 2. Aplicar cizalladura (shear) + compresión Y
        // 3. Devolver a `(anchorX + offsetX, baseY + offsetY)`
        let shearAndSquash = CGAffineTransform(
            a: 1.0,
            b: 0.0,
            c: shearX,
            d: scaleY,
            tx: 0.0,
            ty: 0.0
        )

        let castTransform = CGAffineTransform(translationX: -anchorX, y: -baseY)
            .concatenating(shearAndSquash)
            .concatenating(CGAffineTransform(translationX: anchorX + offsetX, y: baseY + offsetY))

        let projectedMask = positionedMask.transformed(by: castTransform)

        let tintedShadow = tintMaskToShadow(
            mask: projectedMask,
            opacity: parameters.opacity,
            shadowTint: StudioColor(red: 0.08, green: 0.09, blue: 0.12, alpha: 1.0)
        )

        // Desenfoque gaussiano amplio proporcional a la resolución del lienzo.
        let blur = CIFilter.gaussianBlur()
        blur.inputImage = tintedShadow
        blur.radius = Float(max(2.0, parameters.blurRadius * resolutionScale))

        return (blur.outputImage ?? tintedShadow).cropped(to: canvasRect)
    }

    /// Convierte una máscara en escala de grises `[0, 1]` (canal R) en una imagen RGBA
    /// premultiplicada del color de sombra con la opacidad deseada.
    private static func tintMaskToShadow(
        mask: CIImage,
        opacity: Double,
        shadowTint: StudioColor
    ) -> CIImage {
        let clampedOpacity = CGFloat(min(max(opacity, 0.0), 1.0))

        // Usamos el canal rojo de la máscara como alfa de salida y multiplicamos RGB por alfa.
        let matrix = CIFilter.colorMatrix()
        matrix.inputImage = mask
        matrix.rVector = CIVector(x: CGFloat(shadowTint.red) * clampedOpacity, y: 0, z: 0, w: 0)
        matrix.gVector = CIVector(x: CGFloat(shadowTint.green) * clampedOpacity, y: 0, z: 0, w: 0)
        matrix.bVector = CIVector(x: CGFloat(shadowTint.blue) * clampedOpacity, y: 0, z: 0, w: 0)
        matrix.aVector = CIVector(x: clampedOpacity, y: 0, z: 0, w: 0)
        matrix.biasVector = CIVector(x: 0, y: 0, z: 0, w: 0)

        return matrix.outputImage ?? mask
    }
}
