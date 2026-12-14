import SwiftUI

/// Controles de armonización de luz y color aplicados exclusivamente al producto
/// más intensidad del shader Metal de Light Wrap (1%–3%) y erosión de bordes (1–2 px).
public struct LightingControlsView: View {
    @Binding public var lighting: ProductLightingParameters
    @Binding public var maskErosionRadius: Double

    public init(
        lighting: Binding<ProductLightingParameters>,
        maskErosionRadius: Binding<Double>
    ) {
        self._lighting = lighting
        self._maskErosionRadius = maskErosionRadius
    }

    public var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Color del Producto")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.65))
                        .textCase(.uppercase)

                    StudioSliderRow(
                        title: "Exposición",
                        value: $lighting.exposure,
                        range: -2.0...2.0,
                        formattedValue: String(format: "%+.2f EV", lighting.exposure)
                    )
                    StudioSliderRow(
                        title: "Contraste",
                        value: $lighting.contrast,
                        range: 0.5...1.5,
                        formattedValue: "\(Int(lighting.contrast * 100))%"
                    )
                    StudioSliderRow(
                        title: "Temperatura",
                        value: $lighting.temperatureShift,
                        range: -1500.0...1500.0,
                        formattedValue: String(format: "%+.0f K", lighting.temperatureShift)
                    )
                }
                .padding(12)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))

                VStack(alignment: .leading, spacing: 10) {
                    Text("Integración y Bordes (GPU)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.65))
                        .textCase(.uppercase)

                    StudioSliderRow(
                        title: "Light Wrap (Metal)",
                        value: $lighting.lightWrapIntensity,
                        range: 0.0...0.03,
                        formattedValue: String(format: "%.1f%%", lighting.lightWrapIntensity * 100.0)
                    )
                    StudioSliderRow(
                        title: "Refinamiento de Borde",
                        value: $maskErosionRadius,
                        range: 1.0...2.0,
                        formattedValue: String(format: "%.1f px", maskErosionRadius)
                    )
                }
                .padding(12)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }
}
