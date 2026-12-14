import Foundation
import CoreGraphics

/// Representación `Sendable` e independiente de framework UI de un color sRGB en [0, 1].
public struct StudioColor: Equatable, Hashable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1.0) {
        self.red = min(max(red, 0.0), 1.0)
        self.green = min(max(green, 0.0), 1.0)
        self.blue = min(max(blue, 0.0), 1.0)
        self.alpha = min(max(alpha, 0.0), 1.0)
    }

    public init(hex: UInt32, alpha: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b, alpha: alpha)
    }

    // Colores predefinidos de estudio
    public static let pureWhite = StudioColor(hex: 0xFFFFFF)
    public static let warmIvory = StudioColor(hex: 0xF7F4EF)
    public static let coolStudioGray = StudioColor(hex: 0xECEEF2)
    public static let softSand = StudioColor(hex: 0xE8DFD5)
    public static let blushPastel = StudioColor(hex: 0xF4E4E1)
    public static let sagePastel = StudioColor(hex: 0xE2EAE4)
    public static let skyPastel = StudioColor(hex: 0xE1ECF4)
    public static let charcoalStudio = StudioColor(hex: 0x1F2227)
}

/// Texturas de superficie generadas 100% on-device.
public enum SurfaceTextureKind: String, CaseIterable, Identifiable, Sendable, Equatable {
    case marble
    case wood
    case concrete

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .marble: return "Mármol"
        case .wood: return "Madera"
        case .concrete: return "Concreto"
        }
    }

    /// Color dominante usado para el efecto Light Wrap cuando la superficie está activa.
    public var dominantColor: StudioColor {
        switch self {
        case .marble: return StudioColor(hex: 0xEFEFED)
        case .wood: return StudioColor(hex: 0xC8A57E)
        case .concrete: return StudioColor(hex: 0xB8BABD)
        }
    }
}

/// Configuración del fondo del estudio.
public enum BackgroundStyle: Equatable, Sendable {
    case solid(StudioColor)
    case gradient(top: StudioColor, bottom: StudioColor)
    case texture(SurfaceTextureKind)
    case transparent

    /// Color dominante del fondo que alimenta el shader de Light Wrap.
    public var dominantColor: StudioColor {
        switch self {
        case .solid(let color):
            return color
        case .gradient(let top, let bottom):
            return StudioColor(
                red: (top.red + bottom.red) * 0.5,
                green: (top.green + bottom.green) * 0.5,
                blue: (top.blue + bottom.blue) * 0.5,
                alpha: 1.0
            )
        case .texture(let kind):
            return kind.dominantColor
        case .transparent:
            return .pureWhite
        }
    }

    public var isTransparent: Bool {
        if case .transparent = self { return true }
        return false
    }
}

/// Colección de presets de fondo listos para usar en e-commerce.
public struct BackgroundPreset: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let style: BackgroundStyle

    public init(id: String, name: String, style: BackgroundStyle) {
        self.id = id
        self.name = name
        self.style = style
    }

    public static let solidPresets: [BackgroundPreset] = [
        BackgroundPreset(id: "solid_white", name: "Blanco Puro", style: .solid(.pureWhite)),
        BackgroundPreset(id: "solid_ivory", name: "Marfil", style: .solid(.warmIvory)),
        BackgroundPreset(id: "solid_gray", name: "Gris Estudio", style: .solid(.coolStudioGray)),
        BackgroundPreset(id: "solid_sand", name: "Arena", style: .solid(.softSand)),
        BackgroundPreset(id: "solid_blush", name: "Rosa Suave", style: .solid(.blushPastel)),
        BackgroundPreset(id: "solid_sage", name: "Salvia", style: .solid(.sagePastel)),
        BackgroundPreset(id: "solid_sky", name: "Cielo", style: .solid(.skyPastel)),
        BackgroundPreset(id: "solid_charcoal", name: "Carbón", style: .solid(.charcoalStudio))
    ]

    public static let gradientPresets: [BackgroundPreset] = [
        BackgroundPreset(
            id: "grad_studio",
            name: "Ciclorama",
            style: .gradient(top: StudioColor(hex: 0xF8F9FB), bottom: StudioColor(hex: 0xDDE1E7))
        ),
        BackgroundPreset(
            id: "grad_warm",
            name: "Luz Cálida",
            style: .gradient(top: StudioColor(hex: 0xFDF8F3), bottom: StudioColor(hex: 0xE6D3C0))
        ),
        BackgroundPreset(
            id: "grad_dawn",
            name: "Amanecer",
            style: .gradient(top: StudioColor(hex: 0xF6ECEF), bottom: StudioColor(hex: 0xD9E4EC))
        ),
        BackgroundPreset(
            id: "grad_obsidian",
            name: "Obsidiana",
            style: .gradient(top: StudioColor(hex: 0x353942), bottom: StudioColor(hex: 0x15171B))
        )
    ]

    public static let texturePresets: [BackgroundPreset] = SurfaceTextureKind.allCases.map { kind in
        BackgroundPreset(id: "tex_\(kind.rawValue)", name: kind.displayName, style: .texture(kind))
    }
}
