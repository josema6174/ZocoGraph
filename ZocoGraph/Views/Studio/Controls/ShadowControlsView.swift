import SwiftUI

/// Presets comerciales de un toque para sombras de estudio.
private enum ShadowQuickPreset: String, CaseIterable, Identifiable {
    case none = "Sin sombra"
    case grounded = "Apoyada"
    case studio = "Estudio"
    case floating = "Flotante"

    var id: String { rawValue }
}

/// Pestaña `Sombras` simplificada (sin scroll vertical, sin toggles ni sliders):
/// 4 presets de un toque + Matriz Cartesiana 2D que adapta dirección y presencia
/// directamente sobre `ContactShadowParameters` y `CastShadowParameters`.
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
        VStack(spacing: 10) {
            // Fila superior: 4 presets visuales de un toque
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(ShadowQuickPreset.allCases) { preset in
                        StudioPillButton(
                            title: preset.rawValue,
                            isSelected: activePreset == preset
                        ) {
                            applyPreset(preset)
                        }
                    }
                }
                .padding(.horizontal, 16)
            }

            // Matriz Touch Cartesiana 2D:
            // - Eje X (Izquierda ↔ Derecha): dirección lateral de la sombra (centro = cenital)
            // - Eje Y (Sutil ↔ Marcada): presencia, suavidad y compresión base proporcionales
            CartesianTouchPad(
                x: shadowDirectionXBinding,
                y: shadowPresenceYBinding,
                leftLabel: "Izquierda",
                rightLabel: "Derecha",
                topLabel: "Marcada",
                bottomLabel: "Sutil",
                isDimmed: !contactShadow.isEnabled && !castShadow.isEnabled,
                onInteractStart: {
                    if !contactShadow.isEnabled && !castShadow.isEnabled {
                        applyPreset(.studio)
                    }
                },
                onReset: {
                    applyPreset(.studio)
                    castShadow.lightAngleDegrees = 90.0
                    castShadow.distance = 0.34
                }
            )
            .padding(.horizontal, 16)
        }
        .padding(.vertical, 8)
    }

    // MARK: - Detección y Aplicación de Presets

    private var activePreset: ShadowQuickPreset {
        if !contactShadow.isEnabled && !castShadow.isEnabled {
            return .none
        }
        if contactShadow.isEnabled && !castShadow.isEnabled {
            return .grounded
        }
        if castShadow.isEnabled && castShadow.blurRadius >= 54.0 && contactShadow.opacity <= 0.50 {
            return .floating
        }
        return .studio
    }

    private func applyPreset(_ preset: ShadowQuickPreset) {
        switch preset {
        case .none:
            contactShadow.isEnabled = false
            castShadow.isEnabled = false

        case .grounded:
            contactShadow = ContactShadowParameters(
                isEnabled: true,
                opacity: 0.64,
                verticalCompression: 0.18,
                blurRadius: 12.0
            )
            castShadow.isEnabled = false

        case .studio:
            contactShadow = ContactShadowParameters(
                isEnabled: true,
                opacity: 0.72,
                verticalCompression: 0.20,
                blurRadius: 14.0
            )
            castShadow = CastShadowParameters(
                isEnabled: true,
                lightAngleDegrees: 42.0,
                distance: 0.38,
                blurRadius: 36.0,
                opacity: 0.22
            )

        case .floating:
            contactShadow = ContactShadowParameters(
                isEnabled: true,
                opacity: 0.42,
                verticalCompression: 0.25,
                blurRadius: 28.0
            )
            castShadow = CastShadowParameters(
                isEnabled: true,
                lightAngleDegrees: 90.0,
                distance: 0.62,
                blurRadius: 62.0,
                opacity: 0.25
            )
        }
    }

    // MARK: - Adaptadores Bidireccionales hacia el Motor Existente

    /// Eje X `[-1, +1]` ↔ ángulo lateral de luz `165° (izq) ... 90° (cenital) ... 15° (der)`.
    private var shadowDirectionXBinding: Binding<Double> {
        Binding(
            get: {
                guard castShadow.isEnabled else { return 0.0 }
                let normalized = (90.0 - castShadow.lightAngleDegrees) / 75.0
                return min(max(normalized, -1.0), 1.0)
            },
            set: { newX in
                let clampedX = min(max(newX, -1.0), 1.0)
                if !contactShadow.isEnabled {
                    contactShadow.isEnabled = true
                }
                if abs(clampedX) > 0.04 && !castShadow.isEnabled {
                    castShadow.isEnabled = true
                }
                castShadow.lightAngleDegrees = 90.0 - clampedX * 75.0
                let presenceT = (shadowPresenceYBinding.wrappedValue + 1.0) * 0.5
                castShadow.distance = min(max(0.18 + presenceT * 0.42 + abs(clampedX) * 0.28, 0.0), 1.0)
            }
        )
    }

    /// Eje Y `[-1, +1]` ↔ presencia y suavidad combinadas (sutil/pegada ↔ marcada/difusa).
    private var shadowPresenceYBinding: Binding<Double> {
        Binding(
            get: {
                guard contactShadow.isEnabled || castShadow.isEnabled else { return -0.3 }
                let t = (contactShadow.opacity - 0.42) / 0.44
                return min(max(t * 2.0 - 1.0, -1.0), 1.0)
            },
            set: { newY in
                let clampedY = min(max(newY, -1.0), 1.0)
                let t = (clampedY + 1.0) * 0.5 // 0 = sutil y pegada, 1 = marcada y difusa

                contactShadow.isEnabled = true
                contactShadow.opacity = 0.42 + t * 0.44
                contactShadow.blurRadius = 8.0 + t * 18.0
                contactShadow.verticalCompression = 0.15 + t * 0.10

                if castShadow.isEnabled {
                    let currentX = shadowDirectionXBinding.wrappedValue
                    castShadow.opacity = 0.11 + t * 0.21
                    castShadow.blurRadius = 20.0 + t * 48.0
                    castShadow.distance = min(max(0.18 + t * 0.42 + abs(currentX) * 0.28, 0.0), 1.0)
                }
            }
        )
    }
}
