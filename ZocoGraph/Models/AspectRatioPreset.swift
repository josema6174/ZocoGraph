import Foundation

/// Presets de relación de aspecto orientados a e-commerce y redes sociales.
public enum AspectRatioPreset: String, CaseIterable, Identifiable, Sendable, Equatable {
    case square = "1:1"
    case portrait = "4:5"
    case story = "9:16"
    case catalog = "3:4"
    case landscape = "16:9"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .square: return "1:1"
        case .portrait: return "4:5"
        case .story: return "9:16"
        case .catalog: return "3:4"
        case .landscape: return "16:9"
        }
    }

    public var subtitle: String {
        switch self {
        case .square: return "Cuadrado"
        case .portrait: return "Post"
        case .story: return "Historia"
        case .catalog: return "Catálogo"
        case .landscape: return "Banner"
        }
    }

    /// Relación ancho / alto del lienzo.
    public var ratio: CGFloat {
        switch self {
        case .square: return 1.0
        case .portrait: return 4.0 / 5.0
        case .story: return 9.0 / 16.0
        case .catalog: return 3.0 / 4.0
        case .landscape: return 16.0 / 9.0
        }
    }

    /// Calcula las dimensiones del lienzo ajustadas a un lado mayor dado,
    /// asegurando dimensiones pares y mayores a cero para compatibilidad con GPU/Video.
    public func canvasSize(maxDimension: CGFloat) -> CGSize {
        let clampedMax = max(2.0, floor(maxDimension))
        let width: CGFloat
        let height: CGFloat

        if ratio >= 1.0 {
            width = clampedMax
            height = clampedMax / ratio
        } else {
            height = clampedMax
            width = clampedMax * ratio
        }

        let evenWidth = max(2.0, floor(width / 2.0) * 2.0)
        let evenHeight = max(2.0, floor(height / 2.0) * 2.0)
        return CGSize(width: evenWidth, height: evenHeight)
    }
}
