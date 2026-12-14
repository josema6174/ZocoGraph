import Foundation

/// Formato de exportación a resolución completa.
public enum ExportFormat: String, CaseIterable, Identifiable, Sendable, Equatable {
    case png
    case jpeg

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .png: return "PNG"
        case .jpeg: return "JPEG"
        }
    }

    public var fileExtension: String {
        switch self {
        case .png: return "png"
        case .jpeg: return "jpg"
        }
    }
}

/// Configuración elegida por el usuario para la exportación Full-Res.
public struct ExportConfiguration: Equatable, Sendable {
    public var format: ExportFormat
    /// Solo aplicable a PNG; cuando es `true`, omite el fondo sólido/textura manteniendo alfa.
    public var transparentBackground: Bool
    /// Calidad JPEG en [0.7, 1.0].
    public var jpegQuality: Double

    public init(
        format: ExportFormat = .png,
        transparentBackground: Bool = false,
        jpegQuality: Double = 0.94
    ) {
        self.format = format
        self.transparentBackground = (format == .png) ? transparentBackground : false
        self.jpegQuality = min(max(jpegQuality, 0.7), 1.0)
    }
}

/// Resultado de una exportación Full-Res lista para guardar o compartir.
public struct ExportedArtifact: Sendable, Equatable {
    public let fileURL: URL
    public let format: ExportFormat
    public let pixelSize: CGSize
    public let byteCount: Int

    public init(fileURL: URL, format: ExportFormat, pixelSize: CGSize, byteCount: Int) {
        self.fileURL = fileURL
        self.format = format
        self.pixelSize = pixelSize
        self.byteCount = byteCount
    }
}
