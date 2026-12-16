import Foundation
import CoreImage
import ImageIO

/// Etapa 1 del Pipeline: Normalización de Orientación EXIF.
///
/// Lee el metadato EXIF (`CGImagePropertyOrientation`) antes de invocar Vision y aplica
/// la orientación de forma determinista para garantizar que la imagen RGB y la máscara
/// generada compartan exactamente las mismas dimensiones y el mismo sistema de coordenadas
/// (CoreImage: origen inferior-izquierdo, eje Y ascendente, normalizado en origen `(0, 0)`).
public enum OrientationNormalizer {

    /// Resultado inmutable de la normalización de orientación.
    public struct NormalizedInput: @unchecked Sendable {
        public let image: CIImage
        public let originalOrientation: CGImagePropertyOrientation
        public let pixelSize: CGSize
    }

    /// Extrae el valor EXIF `CGImagePropertyOrientation` desde los bytes originales
    /// (JPEG, HEIC, PNG, ProRAW) usando `NSNumber` para evitar fallos de bridge `CFNumber` → `UInt32`
    /// y comprobando también el diccionario TIFF si el encabezado raíz no trae la clave.
    public static func readEXIFOrientation(from imageData: Data) -> CGImagePropertyOrientation {
        guard let source = CGImageSourceCreateWithData(imageData as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            return .up
        }

        if let number = properties[kCGImagePropertyOrientation] as? NSNumber,
           let orientation = CGImagePropertyOrientation(rawValue: number.uint32Value) {
            return orientation
        }

        if let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any],
           let number = tiff[kCGImagePropertyTIFFOrientation] as? NSNumber,
           let orientation = CGImagePropertyOrientation(rawValue: number.uint32Value) {
            return orientation
        }

        return .up
    }

    /// Construye una `CIImage` orientada correctamente y anclada al origen `(0, 0)`
    /// en el espacio de coordenadas de CoreImage (origen inferior-izquierdo).
    ///
    /// Usa `.applyOrientationProperty: true` para respetar tanto metadatos EXIF/TIFF
    /// como cajas HEIF (`irot`/`imir`) en fotos HEIC del iPhone, y traslada el origen a `(0, 0)`.
    public static func normalize(imageData: Data) throws -> NormalizedInput {
        let detectedOrientation = readEXIFOrientation(from: imageData)

        guard let orientedImage = CIImage(
            data: imageData,
            options: [.applyOrientationProperty: true]
        ) else {
            throw StudioError.invalidImageData
        }

        let extent = orientedImage.extent
        guard !extent.isEmpty, extent.width > 0, extent.height > 0 else {
            throw StudioError.invalidImageData
        }

        // Normalizamos el origen a (0, 0) en coordenadas CoreImage (eje Y ascendente)
        // para garantizar alineación 1:1 con la máscara generada por Vision.
        let normalized = orientedImage.transformed(
            by: CGAffineTransform(translationX: -extent.origin.x, y: -extent.origin.y)
        )

        return NormalizedInput(
            image: normalized,
            originalOrientation: detectedOrientation,
            pixelSize: normalized.extent.size
        )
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
