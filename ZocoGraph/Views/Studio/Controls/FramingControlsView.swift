import SwiftUI

/// Controles de encuadre: relación de aspecto (`1:1`, `4:5`, `9:16`, `16:9`), escala y márgenes.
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
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Formato de Salida")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.65))
                        .textCase(.uppercase)
                    Spacer()
                    Button("Centrar", action: onResetFraming)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.85))
                }

                HStack(spacing: 10) {
                    ForEach(AspectRatioPreset.allCases) { preset in
                        aspectCard(preset)
                    }
                }

                VStack(spacing: 10) {
                    StudioSliderRow(
                        title: "Escala del Producto",
                        value: $framing.scale,
                        range: 0.35...1.35,
                        formattedValue: "\(Int(framing.scale * 100))%"
                    )

                    StudioSliderRow(
                        title: "Margen de Estudio",
                        value: $framing.margin,
                        range: 0.0...0.35,
                        formattedValue: "\(Int(framing.margin * 100))%"
                    )
                }
                .padding(12)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))

                Text("Arrastra directamente sobre el lienzo para ajustar la posición del producto.")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.55))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }

    private func aspectCard(_ preset: AspectRatioPreset) -> some View {
        let isSelected = (framing.aspectRatio == preset)
        return Button {
            framing.aspectRatio = preset
        } label: {
            VStack(spacing: 4) {
                Text(preset.displayName)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                Text(preset.subtitle)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.65))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 12)
                    .fill(isSelected ? Color.white.opacity(0.22) : Color.white.opacity(0.07))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .stroke(isSelected ? Color.white : Color.clear, lineWidth: 1.5)
            }
        }
        .buttonStyle(.plain)
    }
}
