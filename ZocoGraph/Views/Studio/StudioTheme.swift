import SwiftUI
import UIKit

/// Paleta visual minimalista de alto contraste estilo Apple / Square Photo Studio.
public enum StudioTheme {
    /// Fondo principal `#0A0A0A`
    public static let background = Color(red: 10.0 / 255.0, green: 10.0 / 255.0, blue: 10.0 / 255.0)
    /// Superficie de contenedores y pads `#161618`
    public static let surface = Color(red: 22.0 / 255.0, green: 22.0 / 255.0, blue: 24.0 / 255.0)
    /// Superficie elevada sutil para píldoras activas o estados hover
    public static let elevatedSurface = Color(red: 34.0 / 255.0, green: 34.0 / 255.0, blue: 38.0 / 255.0)
    /// Borde fino `1pt` en blanco al 8% de opacidad
    public static let border = Color.white.opacity(0.08)
    /// Texto primario de alto contraste
    public static let textPrimary = Color.white
    /// Texto secundario discreto
    public static let textSecondary = Color.white.opacity(0.62)
    /// Etiquetas sutiles de bordes y guías
    public static let textMuted = Color.white.opacity(0.42)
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

/// Píldora táctil reutilizable de un toque para presets y categorías.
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
            .foregroundStyle(isSelected ? StudioTheme.background : StudioTheme.textPrimary.opacity(0.82))
            .padding(.horizontal, 13)
            .frame(height: 34)
            .background(
                Capsule()
                    .fill(isSelected ? Color.white : StudioTheme.surface)
            )
            .overlay {
                Capsule()
                    .stroke(isSelected ? Color.clear : StudioTheme.border, lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
    }
}
