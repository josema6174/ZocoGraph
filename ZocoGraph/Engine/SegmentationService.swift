import Foundation
import CoreImage
import Vision

/// Resultado de la Etapa 2 (Segmentación) con máscara alfa alineada 1:1 con la imagen normalizada.
public struct SegmentationOutput: @unchecked Sendable {
    public let subjectImage: CIImage
    public let rawMask: CIImage
    public let pixelSize: CGSize
}

/// Etapa 2 del Pipeline: Segmentación On-Device con Apple Vision (ANE).
///
/// Actor dedicado completamente aislado del hilo principal que ejecuta
/// `VNGenerateForegroundInstanceMaskRequest` sobre imágenes previamente
/// normalizadas por `OrientationNormalizer`.
public actor SegmentationService {

    public init() {}

    /// Ejecuta la segmentación de primer plano 100% on-device sobre la imagen normalizada.
    ///
    /// - Parameter normalizedInput: Imagen RGB cuya orientación EXIF ya fue aplicada
    ///   (por lo que se pasa `orientation: .up` a `VNImageRequestHandler`).
    public func segmentProduct(
        from normalizedInput: OrientationNormalizer.NormalizedInput
    ) throws -> SegmentationOutput {
        let request = VNGenerateForegroundInstanceMaskRequest()

        // Como Etapa 1 ya aplicó la orientación EXIF y trasladó el origen a (0, 0),
        // Vision recibe `.up` y devuelve la máscara en el mismo espacio y dimensiones.
        let handler = VNImageRequestHandler(
            ciImage: normalizedInput.image,
            orientation: .up,
            options: [:]
        )

        do {
            try handler.perform([request])
        } catch {
            throw StudioError.segmentationFailed(error.localizedDescription)
        }

        guard let observation = request.results?.first else {
            throw StudioError.noSubjectDetected
        }

        let instances = observation.allInstances
        guard !instances.isEmpty else {
            throw StudioError.noSubjectDetected
        }

        let maskPixelBuffer: CVPixelBuffer
        do {
            maskPixelBuffer = try observation.generateScaledMaskForImage(
                forInstances: instances,
                from: handler
            )
        } catch {
            throw StudioError.segmentationFailed(error.localizedDescription)
        }

        // Zero-Copy: envolvemos directamente el CVPixelBuffer de Vision como CIImage.
        var maskImage = CIImage(cvPixelBuffer: maskPixelBuffer)

        // Aseguramos alineación exacta al extent (0, 0, width, height) de la imagen RGB.
        let targetSize = normalizedInput.pixelSize
        if maskImage.extent.size != targetSize,
           maskImage.extent.width > 0,
           maskImage.extent.height > 0 {
            let scaleX = targetSize.width / maskImage.extent.width
            let scaleY = targetSize.height / maskImage.extent.height
            maskImage = maskImage.transformed(
                by: CGAffineTransform(scaleX: scaleX, y: scaleY)
            )
        }

        maskImage = maskImage.transformed(
            by: CGAffineTransform(
                translationX: -maskImage.extent.origin.x,
                y: -maskImage.extent.origin.y
            )
        )

        return SegmentationOutput(
            subjectImage: normalizedInput.image,
            rawMask: maskImage,
            pixelSize: targetSize
        )
    }
}
