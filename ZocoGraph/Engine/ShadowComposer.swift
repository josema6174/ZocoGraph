import Foundation
import CoreImage
import CoreImage.CIFilterBuiltins

/// Etapa 4a del Pipeline: Composición de Sombras Realistas en GPU (CoreImage).
///
/// Implementa dos capas de sombra físicamente coherentes tintadas a partir del color
/// dominante del fondo activo y compuestas mediante `CIMultiplyCompositing` sobre fondos opacos
/// (manteniendo composición alfa estándar `sourceOver` cuando se exporta PNG transparente):
///
/// 1. **Sombra de Contacto (*Contact Shadow*):** Aísla el ~15% inferior del producto,
///    lo comprime verticalmente (`15%–25%`) anclado a `subjectFrameInCanvas.minY` (base en CoreImage)
///    y aplica desenfoque suave sobre un lienzo expandido con `CIImage.clear` para abrazar la base
///    sin óvalos duros ni cortes rectangulares.
/// 2. **Sombra Proyectada (*Cast Shadow*):** Escala levemente (`1.02x`) y desplaza suavemente
///    la máscara completa (~8–15 px en preview por defecto) para mantener objetos planos
///    (como cubiertos) apoyados en la mesa sin sensación de flotación.
public enum ShadowComposer {

    /// Compone ambas sombras sobre el fondo (`Cast Shadow` primero, luego `Contact Shadow`)
    /// usando `CIMultiplyCompositing` en fondos opacos y `sourceOver` en fondos transparentes.
    public static func applyStudioShadows(
        over background: CIImage,
        positionedMask: CIImage,
        subjectFrameInCanvas: CGRect,
        backgroundStyle: BackgroundStyle,
        contactParameters: ContactShadowParameters,
        castParameters: CastShadowParameters,
        resolutionScale: Double,
        canvasRect: CGRect
    ) -> CIImage {
        var composite = background
        let isTransparentBG = backgroundStyle.isTransparent
        let dominantColor = backgroundStyle.dominantColor

        // 1. Sombra Proyectada (Cast Shadow)
        if let blurredCastMask = makeBlurredCastMask(
            positionedMask: positionedMask,
            subjectFrameInCanvas: subjectFrameInCanvas,
            parameters: castParameters,
            resolutionScale: resolutionScale,
            canvasRect: canvasRect
        ) {
            let castTint = deriveShadowTint(from: dominantColor, isContact: false)
            composite = compositeShadowMask(
                blurredMask: blurredCastMask,
                over: composite,
                opacity: castParameters.opacity,
                shadowTint: castTint,
                useMultiply: !isTransparentBG,
                canvasRect: canvasRect
            )
        }

        // 2. Sombra de Contacto (Contact Shadow)
        if let blurredContactMask = makeBlurredContactMask(
            positionedMask: positionedMask,
            subjectFrameInCanvas: subjectFrameInCanvas,
            parameters: contactParameters,
            resolutionScale: resolutionScale,
            canvasRect: canvasRect
        ) {
            let contactTint = deriveShadowTint(from: dominantColor, isContact: true)
            composite = compositeShadowMask(
                blurredMask: blurredContactMask,
                over: composite,
                opacity: contactParameters.opacity,
                shadowTint: contactTint,
                useMultiply: !isTransparentBG,
                canvasRect: canvasRect
            )
        }

        return composite.cropped(to: canvasRect)
    }

    // MARK: - Generación de Máscaras de Sombra (Sin Clipping Rectangular)

    /// Construye la máscara difuminada de la sombra de contacto en coordenadas CoreImage.
    ///
    /// Sistema de coordenadas:
    /// - En CoreImage el eje Y crece hacia arriba, por lo que la base del producto
    ///   está en `subjectFrameInCanvas.minY` (NO en `maxY`).
    /// - Antes de `CIGaussianBlur`, la máscara se compone sobre `CIImage.clear` en un
    ///   rectángulo expandido `insetBy(dx: -blurRadius * 3, dy: -blurRadius * 3)` para
    ///   que el desenfoque se desvanezca suavemente a cero sin tocar jamás un borde duro.
    private static func makeBlurredContactMask(
        positionedMask: CIImage,
        subjectFrameInCanvas: CGRect,
        parameters: ContactShadowParameters,
        resolutionScale: Double,
        canvasRect: CGRect
    ) -> CIImage? {
        guard parameters.isEnabled, parameters.opacity > 0.001 else {
            return nil
        }

        let blurRadius = CGFloat(max(2.0, parameters.blurRadius * resolutionScale))
        let pad = ceil(blurRadius * 3.0)
        let expandedRect = canvasRect.insetBy(dx: -pad, dy: -pad)

        let baseY = subjectFrameInCanvas.minY
        let subjectHeight = max(subjectFrameInCanvas.height, 1.0)

        let opaqueBlack = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 1))

        // Aislamos únicamente el ~15% inferior del producto mediante un degradado vertical en la base.
        // IMPORTANTE: color1 DEBE ser negro OPACO (alpha: 1) y ambas entradas deben tener alpha = 1
        // sobre `expandedRect`, ya que en Porter-Duff Multiply (C_out = C_s*C_d + C_s*(1-A_d) + C_d*(1-A_s))
        // cualquier alpha = 0 provocaría fugas de blanco o barras horizontales fuera del sujeto.
        let baseBandTopY = baseY + subjectHeight * 0.15
        let baseGradient = CIFilter.linearGradient()
        baseGradient.point0 = CGPoint(x: subjectFrameInCanvas.midX, y: baseY)
        baseGradient.color0 = CIColor(red: 1, green: 1, blue: 1, alpha: 1)
        baseGradient.point1 = CGPoint(x: subjectFrameInCanvas.midX, y: baseBandTopY)
        baseGradient.color1 = CIColor(red: 0, green: 0, blue: 0, alpha: 1)

        let baseWeight = (baseGradient.outputImage ?? opaqueBlack)
            .cropped(to: expandedRect)

        let safePositionedMask = positionedMask
            .composited(over: opaqueBlack)
            .cropped(to: expandedRect)

        let multiply = CIFilter.multiplyCompositing()
        multiply.inputImage = safePositionedMask
        multiply.backgroundImage = baseWeight
        let baseMask = (multiply.outputImage ?? safePositionedMask)
            .composited(over: opaqueBlack)
            .cropped(to: expandedRect)

        // Compresión vertical (15%–25%) anclada en `baseY` (CoreImage minY = base inferior)
        // con un descenso sutil (~1.5 px de referencia) y ligera apertura horizontal (1.02x)
        // para abrazar suavemente la base sin generar un óvalo oscuro duro.
        let compressionY = CGFloat(parameters.verticalCompression)
        let verticalDrop = CGFloat(1.5 * resolutionScale)

        let centeredTransform = CGAffineTransform(translationX: -subjectFrameInCanvas.midX, y: -baseY)
            .concatenating(CGAffineTransform(scaleX: 1.02, y: compressionY))
            .concatenating(CGAffineTransform(translationX: subjectFrameInCanvas.midX, y: baseY - verticalDrop))

        let squashedMask = baseMask
            .transformed(by: centeredTransform)
            .composited(over: opaqueBlack)
            .cropped(to: expandedRect)

        let blur = CIFilter.gaussianBlur()
        blur.inputImage = squashedMask
        blur.radius = Float(blurRadius)

        return (blur.outputImage ?? squashedMask).cropped(to: canvasRect)
    }

    /// Construye la máscara difuminada de la sombra proyectada en coordenadas CoreImage.
    ///
    /// Conversión de coordenadas SwiftUI/UIKit → CoreImage:
    /// - `lightAngleDegrees`: `0°` = derecha (`+X`), `90°` = abajo en SwiftUI (`+Y` UI → `-Y` CoreImage).
    /// - Vector direccional CoreImage: `ciDirX = cos(radians)`, `ciDirY = -sin(radians)`.
    /// - El desplazamiento es contenido (~8–15 px por defecto en preview) para que piezas planas
    ///   (como cubiertos) se vean apoyadas y no flotando sobre la superficie.
    private static func makeBlurredCastMask(
        positionedMask: CIImage,
        subjectFrameInCanvas: CGRect,
        parameters: CastShadowParameters,
        resolutionScale: Double,
        canvasRect: CGRect
    ) -> CIImage? {
        guard parameters.isEnabled, parameters.opacity > 0.001 else {
            return nil
        }

        let blurRadius = CGFloat(max(4.0, parameters.blurRadius * resolutionScale))
        let pad = ceil(blurRadius * 3.0)
        let expandedRect = canvasRect.insetBy(dx: -pad, dy: -pad)

        let radians = parameters.lightAngleDegrees * .pi / 180.0

        // Conversión explícita UIKit/SwiftUI (+Y abajo) → CoreImage (+Y arriba).
        let ciDirX = cos(radians)
        let ciDirY = -sin(radians)

        let baseY = subjectFrameInCanvas.minY
        let anchorX = subjectFrameInCanvas.midX

        // Escala 1.02x y cizalladura moderada para envolver la silueta sin despegar el objeto de la mesa.
        let shearX = CGFloat(ciDirX * (0.06 + parameters.distance * 0.28))
        let scaleY = CGFloat(max(0.58, 0.88 - parameters.distance * 0.20))

        // Desplazamiento controlado (~8–15 px en preview 1080px a distancia media).
        let maxShift = min(canvasRect.width, canvasRect.height) * 0.022
        let offsetX = CGFloat(ciDirX * parameters.distance) * maxShift
        let offsetY = CGFloat(ciDirY * parameters.distance) * maxShift * 0.65

        let shearAndScale = CGAffineTransform(
            a: 1.02,
            b: 0.0,
            c: shearX,
            d: scaleY,
            tx: 0.0,
            ty: 0.0
        )

        let castTransform = CGAffineTransform(translationX: -anchorX, y: -baseY)
            .concatenating(shearAndScale)
            .concatenating(CGAffineTransform(translationX: anchorX + offsetX, y: baseY + offsetY))

        // Componemos sobre negro opaco (R = 0, A = 1) en un rectángulo expandido (`±3 * blurRadius`)
        // antes de aplicar CIGaussianBlur para que el desenfoque decaiga suavemente a cero sin bordes duros.
        let opaqueBlack = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 1))
        let projectedMask = positionedMask
            .composited(over: opaqueBlack)
            .transformed(by: castTransform)
            .composited(over: opaqueBlack)
            .cropped(to: expandedRect)

        let blur = CIFilter.gaussianBlur()
        blur.inputImage = projectedMask
        blur.radius = Float(blurRadius)

        return (blur.outputImage ?? projectedMask).cropped(to: canvasRect)
    }

    // MARK: - Tinte Derivado del Fondo y Composición Multiply / SourceOver

    /// Calcula un color de sombra físicamente natural a partir del color dominante del fondo:
    /// conserva su matiz (hue), sube suavemente la saturación si el fondo tiene color y reduce
    /// la luminosidad, evitando sombras grises planas que ensucian fondos cálidos o pastel.
    public static func deriveShadowTint(
        from backgroundColor: StudioColor,
        isContact: Bool
    ) -> StudioColor {
        let (h, s, v) = rgbToHSV(
            r: backgroundColor.red,
            g: backgroundColor.green,
            b: backgroundColor.blue
        )

        // Si el fondo es neutro (blanco/gris puro, S <= 0.02), mantenemos sombra neutra limpia.
        let boostedSaturation: Double = s > 0.02
            ? min(s * 1.45 + 0.08, 0.72)
            : 0.0

        let targetValue: Double = isContact
            ? max(0.10, min(v * 0.24, 0.24))
            : max(0.16, min(v * 0.38, 0.36))

        let (sr, sg, sb) = hsvToRGB(h: h, s: boostedSaturation, v: targetValue)
        return StudioColor(red: sr, green: sg, blue: sb, alpha: 1.0)
    }

    /// Compone la máscara de sombra sobre `background`:
    /// - En fondos opacos (`useMultiply == true`): mapea `m ∈ [0, 1]` a un multiplicador
    ///   `1 - (m * opacity) * (1 - shadowTint)` y aplica `CIMultiplyCompositing`.
    /// - En fondos transparentes (`useMultiply == false`): genera RGBA premultiplicado y aplica `composited(over:)`.
    private static func compositeShadowMask(
        blurredMask: CIImage,
        over background: CIImage,
        opacity: Double,
        shadowTint: StudioColor,
        useMultiply: Bool,
        canvasRect: CGRect
    ) -> CIImage {
        let clampedOpacity = CGFloat(min(max(opacity, 0.0), 1.0))

        if useMultiply {
            // Mapa multiplicativo: fuera de la sombra (m = 0) vale (1, 1, 1, 1) → fondo intacto.
            // Dentro de la sombra (m > 0) oscurece proporcionalmente hacia el tono tintado del fondo.
            let dr = -CGFloat(1.0 - shadowTint.red) * clampedOpacity
            let dg = -CGFloat(1.0 - shadowTint.green) * clampedOpacity
            let db = -CGFloat(1.0 - shadowTint.blue) * clampedOpacity

            let matrix = CIFilter.colorMatrix()
            matrix.inputImage = blurredMask
            matrix.rVector = CIVector(x: dr, y: 0, z: 0, w: 0)
            matrix.gVector = CIVector(x: dg, y: 0, z: 0, w: 0)
            matrix.bVector = CIVector(x: db, y: 0, z: 0, w: 0)
            matrix.aVector = CIVector(x: 0, y: 0, z: 0, w: 0)
            matrix.biasVector = CIVector(x: 1, y: 1, z: 1, w: 1)

            let multiplyMap = (matrix.outputImage ?? CIImage(color: .white)).cropped(to: canvasRect)
            let clamp = CIFilter.colorClamp()
            clamp.inputImage = multiplyMap
            clamp.minComponents = CIVector(x: 0, y: 0, z: 0, w: 1)
            clamp.maxComponents = CIVector(x: 1, y: 1, z: 1, w: 1)

            let multiplyFilter = CIFilter.multiplyCompositing()
            multiplyFilter.inputImage = (clamp.outputImage ?? multiplyMap).cropped(to: canvasRect)
            multiplyFilter.backgroundImage = background
            return (multiplyFilter.outputImage ?? background).cropped(to: canvasRect)
        } else {
            let matrix = CIFilter.colorMatrix()
            matrix.inputImage = blurredMask
            matrix.rVector = CIVector(x: CGFloat(shadowTint.red) * clampedOpacity, y: 0, z: 0, w: 0)
            matrix.gVector = CIVector(x: CGFloat(shadowTint.green) * clampedOpacity, y: 0, z: 0, w: 0)
            matrix.bVector = CIVector(x: CGFloat(shadowTint.blue) * clampedOpacity, y: 0, z: 0, w: 0)
            matrix.aVector = CIVector(x: clampedOpacity, y: 0, z: 0, w: 0)
            matrix.biasVector = CIVector(x: 0, y: 0, z: 0, w: 0)

            let alphaShadow = (matrix.outputImage ?? blurredMask).cropped(to: canvasRect)
            return alphaShadow.composited(over: background).cropped(to: canvasRect)
        }
    }

    // MARK: - Utilidades Puras RGB ↔ HSV

    private static func rgbToHSV(r: Double, g: Double, b: Double) -> (h: Double, s: Double, v: Double) {
        let maxC = max(r, max(g, b))
        let minC = min(r, min(g, b))
        let delta = maxC - minC

        let v = maxC
        let s = maxC > 0.0001 ? (delta / maxC) : 0.0

        var h = 0.0
        if delta > 0.0001 {
            if maxC == r {
                h = ((g - b) / delta).truncatingRemainder(dividingBy: 6.0)
            } else if maxC == g {
                h = ((b - r) / delta) + 2.0
            } else {
                h = ((r - g) / delta) + 4.0
            }
            h /= 6.0
            if h < 0 { h += 1.0 }
        }
        return (h, s, v)
    }

    private static func hsvToRGB(h: Double, s: Double, v: Double) -> (r: Double, g: Double, b: Double) {
        if s <= 0.0001 {
            return (v, v, v)
        }
        let sector = h * 6.0
        let i = Int(floor(sector)) % 6
        let f = sector - floor(sector)
        let p = v * (1.0 - s)
        let q = v * (1.0 - f * s)
        let t = v * (1.0 - (1.0 - f) * s)

        switch i {
        case 0: return (v, t, p)
        case 1: return (q, v, p)
        case 2: return (p, v, t)
        case 3: return (p, q, v)
        case 4: return (t, p, v)
        default: return (v, p, q)
        }
    }
}
