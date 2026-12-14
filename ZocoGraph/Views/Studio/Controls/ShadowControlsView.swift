import SwiftUI

/// Controles interactivos de Sombra de Contacto y Sombra Proyectada.
public struct ShadowControlsView: View {
    @Binding public var contactShadow: ContactShadowParameters
    @Binding public var castShadow: CastShadowParameters

    public init(
        contactShadow: Binding<ContactShadowParameters>,
        castShadow: Binding<CastShadowParameters>
    ) {
        self._contactShadow = contactShadow
        self._castShadow = castShadow
    }

    public var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 14) {
                // Sombra de Contacto
                VStack(alignment: .leading, spacing: 10) {
                    Toggle(isOn: $contactShadow.isEnabled) {
                        Label("Sombra de Contacto", systemImage: "oval.bottomhalf.filled")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                    }
                    .tint(.accentColor)

                    if contactShadow.isEnabled {
                        StudioSliderRow(
                            title: "Intensidad",
                            value: $contactShadow.opacity,
                            range: 0.0...0.90,
                            formattedValue: "\(Int(contactShadow.opacity * 100))%"
                        )
                        StudioSliderRow(
                            title: "Suavidad",
                            value: $contactShadow.blurRadius,
                            range: 4.0...32.0,
                            formattedValue: "\(Int(contactShadow.blurRadius)) px"
                        )
                        StudioSliderRow(
                            title: "Compresión Base",
                            value: $contactShadow.verticalCompression,
                            range: 0.15...0.25,
                            formattedValue: "\(Int(contactShadow.verticalCompression * 100))%"
                        )
                    }
                }
                .padding(12)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))

                // Sombra Proyectada
                VStack(alignment: .leading, spacing: 10) {
                    Toggle(isOn: $castShadow.isEnabled) {
                        Label("Sombra Proyectada", systemImage: "sun.haze.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                    }
                    .tint(.accentColor)

                    if castShadow.isEnabled {
                        StudioSliderRow(
                            title: "Ángulo de Luz",
                            value: $castShadow.lightAngleDegrees,
                            range: 0.0...360.0,
                            formattedValue: "\(Int(castShadow.lightAngleDegrees))°"
                        )
                        StudioSliderRow(
                            title: "Distancia",
                            value: $castShadow.distance,
                            range: 0.0...1.0,
                            formattedValue: "\(Int(castShadow.distance * 100))%"
                        )
                        StudioSliderRow(
                            title: "Suavidad",
                            value: $castShadow.blurRadius,
                            range: 8.0...85.0,
                            formattedValue: "\(Int(castShadow.blurRadius)) px"
                        )
                        StudioSliderRow(
                            title: "Intensidad",
                            value: $castShadow.opacity,
                            range: 0.0...0.35,
                            formattedValue: "\(Int(castShadow.opacity * 100))%"
                        )
                    }
                }
                .padding(12)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }
}

/// Fila reutilizable de slider para controles del estudio.
public struct StudioSliderRow: View {
    public let title: String
    @Binding public var value: Double
    public let range: ClosedRange<Double>
    public let formattedValue: String

    public init(
        title: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        formattedValue: String
    ) {
        self.title = title
        self._value = value
        self.range = range
        self.formattedValue = formattedValue
    }

    public var body: some View {
        VStack(spacing: 4) {
            HStack {
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.white.opacity(0.8))
                Spacer()
                Text(formattedValue)
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.white)
            }
            Slider(value: $value, in: range)
                .tint(.white)
        }
    }
}
