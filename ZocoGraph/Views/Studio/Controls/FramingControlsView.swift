import SwiftUI

/// Pestaña `Encuadre` simplificada (sin scroll vertical ni sliders):
/// píldoras de relación de aspecto listas para vender + acción rápida `Centrar`.
public struct FramingControlsView: View {
    @Binding public var framing: FramingParameters
    public let onResetFraming: () -> Void

    public init(
        framing: Binding<FramingParameters>,
        onResetFraming: @escaping () -> Void
    ) {
        self._framing = framing
        self.onResetFraming = onResetFraming
    }

    public var body: some View {
        VStack(spacing: 14) {
            // Píldoras de relación de aspecto listas para e-commerce y redes
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(AspectRatioPreset.allCases) { preset in
                        aspectPillCard(preset)
                    }
                }
                .padding(.horizontal, 16)
            }

            // Acción rápida de reencuadre automático + guía gestual
            VStack(spacing: 8) {
                Button {
                    StudioHaptics.mediumImpact()
                    onResetFraming()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "viewfinder")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(StudioTheme.accent)
                        Text("Centrar")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(StudioTheme.textPrimary)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .background(StudioTheme.elevatedSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(StudioTheme.border, lineWidth: 1)
                    }
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 16)

                Text("Pellizca o arrastra el producto directamente en el lienzo")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(StudioTheme.textMuted)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }

    private func aspectPillCard(_ preset: AspectRatioPreset) -> some View {
        let isSelected = (framing.aspectRatio == preset)
        return Button {
            StudioHaptics.selection()
            framing.aspectRatio = preset
        } label: {
            VStack(spacing: 6) {
                aspectMiniature(ratio: preset.ratio, isSelected: isSelected)
                    .frame(height: 24)

                VStack(spacing: 1) {
                    Text(preset.displayName)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(isSelected ? StudioTheme.onAccent : StudioTheme.textPrimary)
                    Text(preset.subtitle)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(
                            isSelected ? StudioTheme.onAccent.opacity(0.78) : StudioTheme.textSecondary
                        )
                }
            }
            .frame(width: 78, height: 74)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(isSelected ? StudioTheme.accent : StudioTheme.surface)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(isSelected ? Color.clear : StudioTheme.border, lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
    }

    private func aspectMiniature(ratio: CGFloat, isSelected: Bool) -> some View {
        let maxSide: CGFloat = 20
        let width: CGFloat = ratio >= 1 ? maxSide : maxSide * ratio
        let height: CGFloat = ratio >= 1 ? maxSide / ratio : maxSide

        return RoundedRectangle(cornerRadius: 3, style: .continuous)
            .stroke(
                isSelected ? StudioTheme.onAccent : StudioTheme.textPrimary.opacity(0.75),
                lineWidth: 1.5
            )
            .frame(width: max(width, 9), height: max(height, 9))
    }
}
