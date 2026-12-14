import SwiftUI
import UIKit

/// Sistema visual oficial adaptado al ecosistema ZOCO (`zocopagos.com` y `zocotickets.com`).
///
/// Paleta de marca extraída del ecosistema Zoco:
/// - Acento primario Lima Zoco: `#B1C20E` (hover/brillo `#BAC819`, profundo `#8FA80A`)
/// - Pizarra oscura Zoco: `#2D3035` y superficie `#212429` sobre fondo `#14161A`
/// - Neutros limpios: `#F9FAFB` (texto primario) y `#98A2B3` (texto secundario)
public enum StudioTheme {
    /// Fondo principal oscuro Zoco `#14161A`
    public static let background = Color(red: 20.0 / 255.0, green: 22.0 / 255.0, blue: 26.0 / 255.0)
    /// Superficie de tarjetas y pads `#212429` (idéntico al fondo del ícono ZocoGraph)
    public static let surface = Color(red: 33.0 / 255.0, green: 36.0 / 255.0, blue: 41.0 / 255.0)
    /// Superficie elevada / pizarra oficial Zoco `#2D3035`
    public static let elevatedSurface = Color(red: 45.0 / 255.0, green: 48.0 / 255.0, blue: 53.0 / 255.0)
    /// Verde lima oficial Zoco `#B1C20E` (CTAs, estados activos y acentos de marca)
    public static let accent = Color(red: 177.0 / 255.0, green: 194.0 / 255.0, blue: 14.0 / 255.0)
    /// Variante brillante `#BAC819` para realces sutiles
    public static let accentBright = Color(red: 186.0 / 255.0, green: 200.0 / 255.0, blue: 25.0 / 255.0)
    /// Variante profunda `#8FA80A`
    public static let accentDeep = Color(red: 143.0 / 255.0, green: 168.0 / 255.0, blue: 10.0 / 255.0)
    /// Resplandor suave del anillo de enfoque (`rgba(177, 194, 14, 0.28)`)
    public static let accentGlow = Color(red: 177.0 / 255.0, green: 194.0 / 255.0, blue: 14.0 / 255.0).opacity(0.28)
    /// Texto oscuro de alto contraste sobre botones lima `#14161A`
    public static let onAccent = Color(red: 20.0 / 255.0, green: 22.0 / 255.0, blue: 26.0 / 255.0)
    /// Borde fino `1pt` translúcido estilo glass Zoco
    public static let border = Color.white.opacity(0.10)
    /// Borde destacado con tinte lima sutil
    public static let accentBorder = Color(red: 177.0 / 255.0, green: 194.0 / 255.0, blue: 14.0 / 255.0).opacity(0.45)
    /// Texto primario `#F9FAFB`
    public static let textPrimary = Color(red: 249.0 / 255.0, green: 250.0 / 255.0, blue: 251.0 / 255.0)
    /// Texto secundario oficial Zoco `#98A2B3`
    public static let textSecondary = Color(red: 152.0 / 255.0, green: 162.0 / 255.0, blue: 179.0 / 255.0)
    /// Etiquetas discretas
    public static let textMuted = Color(red: 152.0 / 255.0, green: 162.0 / 255.0, blue: 179.0 / 255.0).opacity(0.68)

    /// Degradado sutil estilo glass-card usado en Zoco Pagos.
    public static var glassHighlight: LinearGradient {
        LinearGradient(
            colors: [Color.white.opacity(0.08), Color.clear],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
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

/// Píldora táctil reutilizable de un toque con estilo ZOCO (`#B1C20E` activo sobre `#212429`).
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
                        .font(.system(size: 12, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(isSelected ? StudioTheme.onAccent : StudioTheme.textPrimary.opacity(0.86))
            .padding(.horizontal, 14)
            .frame(height: 34)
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

/// Etiqueta compacta reutilizable para indicar que la app se encuentra en fase de demo.
public struct ZocoDemoBadge: View {
    public let compact: Bool

    public init(compact: Bool = false) {
        self.compact = compact
    }

    public var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(StudioTheme.accent)
                .frame(width: compact ? 6 : 7, height: compact ? 6 : 7)

            Text(compact ? "DEMO" : "FASE DEMO")
                .font(.system(size: compact ? 10 : 11, weight: .bold))
                .tracking(0.8)
                .foregroundStyle(StudioTheme.accentBright)
        }
        .padding(.horizontal, compact ? 8 : 12)
        .padding(.vertical, compact ? 4 : 6)
        .background(StudioTheme.accent.opacity(0.14), in: Capsule())
        .overlay {
            Capsule().stroke(StudioTheme.accentBorder, lineWidth: 1)
        }
    }
}
