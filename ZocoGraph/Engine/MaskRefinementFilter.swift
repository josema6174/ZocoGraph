import Foundation
import CoreImage
import CoreImage.CIFilterBuiltins

/// Etapa 3 del Pipeline: Refinamiento de Bordes (Alpha Matting).
///
/// Aplica erosión morfológica mínima (`CIMorphologyMinimum` de 1 a 2 px) para
/// eliminar halos residuales del fondo original y suavizado guiado (`CIGuidedFilter`)
/// usando la imagen RGB como guía de contorno.
public enum MaskRefinementFilter {

    /// Refina la máscara cruda de Vision preservando bordes nítidos y sin halos.
    ///
    /// - Parameters:
    ///   - rawMask: Máscara alfa en escala de grises `[0, 1]` proveniente de Vision.
    ///   - guideImage: Imagen RGB normalizada del producto (mismas dimensiones que `rawMask`).
    ///   - erosionRadiusPx: Radio de erosión en píxeles de referencia (1.0...2.0 px sobre 1080px).
    ///   - resolutionScale: Factor proporcional al tamaño actual (`maxDim / 1080.0`) para que
    ///     Preview y Exportación Full-Res produzcan exactamente el mismo refinamiento visual.
    public static func refine(
        rawMask: CIImage,
        guideImage: CIImage,
        erosionRadiusPx: Double,
        resolutionScale: Double
    ) -> CIImage {
        let clampedBaseRadius = min(max(erosionRadiusPx, 1.0), 2.0)
        let scaledErosionRadius = Float(max(1.0, clampedBaseRadius * resolutionScale))
        let targetExtent = rawMask.extent

        // 1. Erosión morfológica mínima (CIMorphologyMinimum) para recortar halos del fondo.
        let clampedMask = rawMask.clampedToExtent()
        let morphology = CIFilter.morphologyMinimum()
        morphology.inputImage = clampedMask
        morphology.radius = scaledErosionRadius

        let erodedMask = (morphology.outputImage ?? rawMask).cropped(to: targetExtent)

        // 2. Suavizado guiado (CIGuidedFilter) guiado por la imagen RGB original.
        //    CIGuidedFilter requiere entradas con extensión finita (no infinita).
        let guidedOutput: CIImage
        if let guided = CIFilter(name: "CIGuidedFilter") {
            let guidedRadius = Float(max(2.0, 4.0 * resolutionScale))
            guided.setValue(erodedMask.cropped(to: targetExtent), forKey: kCIInputImageKey)
            guided.setValue(guideImage.cropped(to: targetExtent), forKey: "inputGuideImage")
            guided.setValue(guidedRadius, forKey: kCIInputRadiusKey)
            guided.setValue(Float(0.002), forKey: "inputEpsilon")
            if let candidate = guided.outputImage, !candidate.extent.isEmpty {
                guidedOutput = candidate.cropped(to: targetExtent)
            } else {
                guidedOutput = erodedMask
            }
        } else {
            // Fallback de contorno suave en caso de que el filtro no esté disponible.
            let blur = CIFilter.gaussianBlur()
            blur.inputImage = erodedMask.clampedToExtent()
            blur.radius = Float(max(0.5, 0.75 * resolutionScale))
            guidedOutput = (blur.outputImage ?? erodedMask).cropped(to: targetExtent)
        }

        // 3. Clamp estricto a [0, 1] para evitar sobrepasos numéricos en la composición.
        let clampFilter = CIFilter.colorClamp()
        clampFilter.inputImage = guidedOutput
        clampFilter.minComponents = CIVector(x: 0, y: 0, z: 0, w: 0)
        clampFilter.maxComponents = CIVector(x: 1, y: 1, z: 1, w: 1)

        return (clampFilter.outputImage ?? guidedOutput).cropped(to: targetExtent)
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

        let proxyMax: CGFloat = 128.0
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

        let threshold: UInt8 = 24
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
