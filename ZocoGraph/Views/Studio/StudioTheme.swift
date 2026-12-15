import SwiftUI
import UIKit

/// Sistema visual adaptado a la identidad de Zoco (`zocopagos.com` y `zocotickets.com`).
///
/// Reglas de sobriedad visual:
/// - Superficies opacas y planas (`#14161A`, `#212429`, `#2D3035`), sin glows ni falsos brillos.
/// - El verde lima Zoco (`#B1C20E`) se reserva para elementos interactivos, estado activo y CTA.
/// - Toda la tipografía usa estilos Dynamic Type del sistema (`.body`, `.subheadline`, `.footnote`, `.caption`).
public enum StudioTheme {
    /// Fondo principal oscuro Zoco `#14161A`
    public static let background = Color(red: 20.0 / 255.0, green: 22.0 / 255.0, blue: 26.0 / 255.0)
    /// Superficie de controles y contenedores `#212429`
    public static let surface = Color(red: 33.0 / 255.0, green: 36.0 / 255.0, blue: 41.0 / 255.0)
    /// Superficie elevada / pizarra oficial Zoco `#2D3035`
    public static let elevatedSurface = Color(red: 45.0 / 255.0, green: 48.0 / 255.0, blue: 53.0 / 255.0)
    /// Verde lima oficial Zoco `#B1C20E` (reservado para interacción y estado activo)
    public static let accent = Color(red: 177.0 / 255.0, green: 194.0 / 255.0, blue: 14.0 / 255.0)
    /// Variante clara `#BAC819` para alto contraste puntual sobre fondo oscuro
    public static let accentBright = Color(red: 186.0 / 255.0, green: 200.0 / 255.0, blue: 25.0 / 255.0)
    /// Texto oscuro de alto contraste sobre `#B1C20E`
    public static let onAccent = Color(red: 20.0 / 255.0, green: 22.0 / 255.0, blue: 26.0 / 255.0)
    /// Separador sutil `1pt`
    public static let border = Color.white.opacity(0.09)
    /// Borde de enfoque activo
    public static let accentBorder = Color(red: 177.0 / 255.0, green: 194.0 / 255.0, blue: 14.0 / 255.0).opacity(0.45)
    /// Texto primario `#F9FAFB`
    public static let textPrimary = Color(red: 249.0 / 255.0, green: 250.0 / 255.0, blue: 251.0 / 255.0)
    /// Texto secundario `#98A2B3`
    public static let textSecondary = Color(red: 152.0 / 255.0, green: 162.0 / 255.0, blue: 179.0 / 255.0)
    /// Etiquetas discretas
    public static let textMuted = Color(red: 152.0 / 255.0, green: 162.0 / 255.0, blue: 179.0 / 255.0).opacity(0.72)
}

/// Generador háptico ligero centralizado para la capa de vistas SwiftUI.
@MainActor
public enum StudioHaptics {
    public static func lightImpact() {
        let generator = UIImpactFeedbackGenerator(style: .light)
        generator.prepare()
        generator.impactOccurred()
    }

    public static func mediumImpact() {
        let generator = UIImpactFeedbackGenerator(style: .medium)
        generator.prepare()
        generator.impactOccurred()
    }

    public static func selection() {
        let generator = UISelectionFeedbackGenerator()
        generator.prepare()
        generator.selectionChanged()
    }
}

/// Píldora táctil reutilizable de un toque con Dynamic Type y estilo Zoco.
public struct StudioPillButton: View {
    public let title: String
    public let systemImage: String?
    public let isSelected: Bool
    public let action: () -> Void

    public init(
        title: String,
        systemImage: String? = nil,
        isSelected: Bool,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.isSelected = isSelected
        self.action = action
    }

    public var body: some View {
        Button {
            StudioHaptics.selection()
            action()
        } label: {
            HStack(spacing: 5) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.footnote.weight(.semibold))
                }
                Text(title)
                    .font(.footnote.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(isSelected ? StudioTheme.onAccent : StudioTheme.textPrimary.opacity(0.88))
            .padding(.horizontal, 14)
            .frame(minHeight: 34)
            .background(
                Capsule()
                    .fill(isSelected ? StudioTheme.accent : StudioTheme.surface)
            )
            .overlay {
                Capsule()
                    .stroke(isSelected ? Color.clear : StudioTheme.border, lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
    }
}

/// Etiqueta sobria de estado de versión demo (sin punto decorativo ni mayúsculas espaciadas).
public struct ZocoDemoBadge: View {
    public let compact: Bool

    public init(compact: Bool = false) {
        self.compact = compact
    }

    public var body: some View {
        Text(compact ? "Demo" : "Versión demo")
            .font(compact ? .caption2.weight(.semibold) : .footnote.weight(.semibold))
            .foregroundStyle(StudioTheme.textSecondary)
            .padding(.horizontal, compact ? 8 : 11)
            .padding(.vertical, compact ? 3 : 5)
            .background(StudioTheme.elevatedSurface, in: Capsule())
            .overlay {
                Capsule().stroke(StudioTheme.border, lineWidth: 1)
            }
    }
}
