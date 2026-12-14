import Foundation
import CoreImage
import ImageIO

/// Etapa 1 del Pipeline: Normalización de Orientación EXIF.
///
/// Lee el metadato EXIF (`CGImagePropertyOrientation`) antes de invocar Vision para
/// garantizar que la imagen RGB y la máscara generada compartan exactamente las mismas
/// dimensiones y el mismo sistema de coordenadas (CoreImage: origen inferior-izquierdo,
/// eje Y ascendente, normalizado en origen `(0, 0)`).
public enum OrientationNormalizer {

    /// Resultado inmutable de la normalización de orientación.
    public struct NormalizedInput: @unchecked Sendable {
        public let image: CIImage
        public let originalOrientation: CGImagePropertyOrientation
        public let pixelSize: CGSize
    }

    /// Extrae el valor EXIF `CGImagePropertyOrientation` desde los bytes originales
    /// (JPEG, HEIC, PNG, ProRAW) sin decodificar la imagen a CPU/`UIImage`.
    public static func readEXIFOrientation(from imageData: Data) -> CGImagePropertyOrientation {
        guard let source = CGImageSourceCreateWithData(imageData as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let rawValue = properties[kCGImagePropertyOrientation] as? UInt32,
              let orientation = CGImagePropertyOrientation(rawValue: rawValue) else {
            return .up
        }
        return orientation
    }

    /// Construye una `CIImage` orientada correctamente y anclada al origen `(0, 0)`
    /// en el espacio de coordenadas de CoreImage (origen inferior-izquierdo).
    public static func normalize(imageData: Data) throws -> NormalizedInput {
        let orientation = readEXIFOrientation(from: imageData)

        // Creamos la CIImage desactivando la orientación automática implícita para aplicar
        // de forma explícita y determinista el valor EXIF leído previamente.
        guard let rawImage = CIImage(
            data: imageData,
            options: [.applyOrientationProperty: false]
        ) else {
            throw StudioError.invalidImageData
        }

        return try normalize(ciImage: rawImage, orientation: orientation)
    }

    /// Normaliza una `CIImage` existente aplicando la orientación EXIF provista
    /// y trasladando su `extent.origin` a `(0, 0)`.
    public static func normalize(
        ciImage: CIImage,
        orientation: CGImagePropertyOrientation
    ) throws -> NormalizedInput {
        let oriented = ciImage.oriented(orientation)
        let extent = oriented.extent

        guard !extent.isEmpty, extent.width > 0, extent.height > 0 else {
            throw StudioError.invalidImageData
        }

        // Traslación a origen (0, 0) en coordenadas CoreImage (Y hacia arriba)
        // para que cualquier máscara producida por Vision quede alineada 1:1.
        let normalized = oriented.transformed(
            by: CGAffineTransform(translationX: -extent.origin.x, y: -extent.origin.y)
        )

        return NormalizedInput(
            image: normalized,
            originalOrientation: orientation,
            pixelSize: normalized.extent.size
        )
    }
}
