import Foundation
import CoreImage
import CoreImage.CIFilterBuiltins

/// Etapa 3 del Pipeline: Refinamiento de Bordes Anti-Aliased (Alpha Matting).
///
/// 1. Aplica erosión morfológica proporcional (`CIMorphologyMinimum`, 1–2 px de referencia)
///    para recortar halos del fondo original.
/// 2. Aplica un desenfoque gaussiano muy sutil (`CIGaussianBlur`, ~0.9 px escalado) para
///    suavizar el escalonado del kernel cuadrado de la erosión sobre curvas.
/// 3. Refina la pendiente del borde con `CIColorMatrix` (`clamp((m - 0.15) * 1.35, 0, 1)`)
///    para obtener contornos lisos, nítidos y sin halos en Preview y Exportación Full-Res.
public enum MaskRefinementFilter {

    /// Refina la máscara cruda de Vision preservando bordes curvos lisos y sin halos.
    ///
    /// - Parameters:
    ///   - rawMask: Máscara alfa en escala de grises `[0, 1]` proveniente de Vision.
    ///   - guideImage: Imagen RGB normalizada del producto (mismas dimensiones que `rawMask`).
    ///   - erosionRadiusPx: Radio base de erosión (`1.0...2.0` según especificación).
    ///   - resolutionScale: Factor proporcional al tamaño actual (`maxDim / 1080.0`) para que
    ///     Preview y Exportación Full-Res produzcan exactamente el mismo refinamiento visual.
    public static func refine(
        rawMask: CIImage,
        guideImage: CIImage,
        erosionRadiusPx: Double,
        resolutionScale: Double
    ) -> CIImage {
        _ = guideImage
        let targetExtent = rawMask.extent
        let clampedBaseRadius = min(max(erosionRadiusPx, 1.0), 2.0)

        // 1. Erosión morfológica mínima proporcional al ancho de la imagen para eliminar halos.
        //    Ej.: ~1.0 px en preview 1080px y ~2.5–3.5 px en captura Full-Res 12MP.
        let proportionalErosion = (Double(targetExtent.width) / 1600.0) * (clampedBaseRadius / 1.5)
        let scaledErosionRadius = Float(max(1.0, proportionalErosion))

        let morphology = CIFilter.morphologyMinimum()
        morphology.inputImage = rawMask.clampedToExtent()
        morphology.radius = scaledErosionRadius
        let erodedMask = (morphology.outputImage ?? rawMask).cropped(to: targetExtent)

        // 2. Desenfoque gaussiano muy suave (~0.9 px en referencia 1080px, escalado)
        //    para eliminar el escalonado ("dientes de sierra") en bordes curvos.
        let aaBlur = CIFilter.gaussianBlur()
        aaBlur.inputImage = erodedMask.clampedToExtent()
        aaBlur.radius = Float(max(0.85, 0.95 * resolutionScale))
        let softenedMask = (aaBlur.outputImage ?? erodedMask).cropped(to: targetExtent)

        // 3. Curva de contraste de borde anti-aliased:
        //    m' = clamp((m - 0.15) * 1.35, 0, 1) = clamp(m * 1.35 - 0.2025, 0, 1)
        //    Elimina neblina residual < 15% manteniendo transición suave en el perímetro.
        let contrastMatrix = CIFilter.colorMatrix()
        contrastMatrix.inputImage = softenedMask
        let slope: CGFloat = 1.35
        let bias: CGFloat = -0.15 * slope // -0.2025
        contrastMatrix.rVector = CIVector(x: slope, y: 0, z: 0, w: 0)
        contrastMatrix.gVector = CIVector(x: 0, y: slope, z: 0, w: 0)
        contrastMatrix.bVector = CIVector(x: 0, y: 0, z: slope, w: 0)
        contrastMatrix.aVector = CIVector(x: 0, y: 0, z: 0, w: slope)
        contrastMatrix.biasVector = CIVector(x: bias, y: bias, z: bias, w: bias)

        let sharpenedMask = (contrastMatrix.outputImage ?? softenedMask).cropped(to: targetExtent)

        // 4. Clamp estricto a [0, 1] para evitar sobrepasos numéricos en composición GPU.
        let clampFilter = CIFilter.colorClamp()
        clampFilter.inputImage = sharpenedMask
        clampFilter.minComponents = CIVector(x: 0, y: 0, z: 0, w: 0)
        clampFilter.maxComponents = CIVector(x: 1, y: 1, z: 1, w: 1)

        return (clampFilter.outputImage ?? sharpenedMask).cropped(to: targetExtent)
    }

    /// Calcula el rectángulo normalizado `[0, 1] x [0, 1]` que encierra el producto real
    /// dentro de la máscara usando un proxy miniatura (128px) para no tocar nunca buffers full-res en CPU.
    ///
    /// Sistema de coordenadas:
    /// - El rectángulo devuelto está en coordenadas **CoreImage** (origen inferior-izquierdo,
    ///   `minY` = base inferior del producto, `maxY` = extremo superior del producto).
    public static func computeNormalizedSubjectBounds(
        mask: CIImage,
        context: CIContext
    ) -> CGRect {
        let extent = mask.extent
        guard extent.width > 0, extent.height > 0 else {
            return CGRect(x: 0, y: 0, width: 1, height: 1)
        }

        let proxyMax: CGFloat = 256.0
        let scale = min(proxyMax / extent.width, proxyMax / extent.height, 1.0)
        let proxyWidth = max(1, Int(floor(extent.width * scale)))
        let proxyHeight = max(1, Int(floor(extent.height * scale)))

        let scaledMask = mask
            .transformed(by: CGAffineTransform(translationX: -extent.origin.x, y: -extent.origin.y))
            .transformed(by: CGAffineTransform(scaleX: CGFloat(proxyWidth) / extent.width,
                                               y: CGFloat(proxyHeight) / extent.height))

        var buffer = [UInt8](repeating: 0, count: proxyWidth * proxyHeight)
        let graySpace = CGColorSpaceCreateDeviceGray()

        // `CIContext.render(_:toBitmap:...)` escribe filas con origen superior-izquierdo
        // (fila 0 = parte superior de la imagen = maxY en CoreImage).
        // Por ello invertimos el eje Y al mapear de fila bitmap a coordenadas CoreImage:
        //   ciY = (proxyHeight - 1 - row)
        context.render(
            scaledMask,
            toBitmap: &buffer,
            rowBytes: proxyWidth,
            bounds: CGRect(x: 0, y: 0, width: proxyWidth, height: proxyHeight),
            format: .L8,
            colorSpace: graySpace
        )

        // Umbral alpha > 0.05 (13 / 255) para incluir contornos finos (p. ej. mangos de cubiertos).
        let threshold: UInt8 = 13
        var minX = proxyWidth
        var maxX = -1
        var minCIY = proxyHeight
        var maxCIY = -1

        for row in 0..<proxyHeight {
            let ciY = proxyHeight - 1 - row
            let rowOffset = row * proxyWidth
            for col in 0..<proxyWidth {
                if buffer[rowOffset + col] >= threshold {
                    if col < minX { minX = col }
                    if col > maxX { maxX = col }
                    if ciY < minCIY { minCIY = ciY }
                    if ciY > maxCIY { maxCIY = ciY }
                }
            }
        }

        guard maxX >= minX, maxCIY >= minCIY else {
            return CGRect(x: 0, y: 0, width: 1, height: 1)
        }

        let normX = CGFloat(minX) / CGFloat(proxyWidth)
        let normY = CGFloat(minCIY) / CGFloat(proxyHeight)
        let normW = CGFloat(maxX - minX + 1) / CGFloat(proxyWidth)
        let normH = CGFloat(maxCIY - minCIY + 1) / CGFloat(proxyHeight)

        return CGRect(x: normX, y: normY, width: normW, height: normH)
    }
}
