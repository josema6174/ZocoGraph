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
            // - Eje X (Izquierda ↔ Derecha): dirección lateral y proyección de la sombra (centro = cenital)
            // - Eje Y (Sutil ↔ Marcada): de luz difusa/suave (abajo) a sombra intensa y definida (arriba)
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
                    castShadow.distance = 0.48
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
        if castShadow.isEnabled
            && castShadow.distance >= 0.72
            && abs(castShadow.lightAngleDegrees - 90.0) <= 18.0 {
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
                opacity: 0.78,
                verticalCompression: 0.20,
                blurRadius: 9.0
            )
            castShadow.isEnabled = false

        case .studio:
            contactShadow = ContactShadowParameters(
                isEnabled: true,
                opacity: 0.82,
                verticalCompression: 0.21,
                blurRadius: 11.0
            )
            castShadow = CastShadowParameters(
                isEnabled: true,
                lightAngleDegrees: 32.0,
                distance: 0.58,
                blurRadius: 24.0,
                opacity: 0.30
            )

        case .floating:
            contactShadow = ContactShadowParameters(
                isEnabled: true,
                opacity: 0.68,
                verticalCompression: 0.25,
                blurRadius: 18.0
            )
            castShadow = CastShadowParameters(
                isEnabled: true,
                lightAngleDegrees: 78.0,
                distance: 0.78,
                blurRadius: 34.0,
                opacity: 0.32
            )
        }
    }

    // MARK: - Adaptadores Bidireccionales hacia el Motor Existente

    /// Eje X `[-1, +1]` ↔ ángulo lateral de luz `172° (izq) ... 90° (cenital) ... 8° (der)`.
    private var shadowDirectionXBinding: Binding<Double> {
        Binding(
            get: {
                guard castShadow.isEnabled else { return 0.0 }
                let normalized = (90.0 - castShadow.lightAngleDegrees) / 82.0
                return min(max(normalized, -1.0), 1.0)
            },
            set: { newX in
                let clampedX = min(max(newX, -1.0), 1.0)
                let currentY = shadowPresenceYBinding.wrappedValue
                let presenceT = (currentY + 1.0) * 0.5

                if !contactShadow.isEnabled {
                    contactShadow.isEnabled = true
                }
                if abs(clampedX) > 0.04 && !castShadow.isEnabled {
                    castShadow.isEnabled = true
                }

                castShadow.lightAngleDegrees = 90.0 - clampedX * 82.0
                if castShadow.isEnabled {
                    applyCastProfile(presenceT: presenceT, horizontalX: clampedX)
                }
            }
        )
    }

    /// Eje Y `[-1, +1]` ↔ presencia y nitidez físicas:
    /// - Abajo (`Sutil`): menor opacidad y desenfoque más amplio/difuso.
    /// - Arriba (`Marcada`): mayor opacidad y desenfoque más contenido para que la sombra destaque con claridad.
    private var shadowPresenceYBinding: Binding<Double> {
        Binding(
            get: {
                guard contactShadow.isEnabled || castShadow.isEnabled else { return -0.3 }
                let t = (contactShadow.opacity - 0.45) / 0.51
                return min(max(t * 2.0 - 1.0, -1.0), 1.0)
            },
            set: { newY in
                let clampedY = min(max(newY, -1.0), 1.0)
                let t = (clampedY + 1.0) * 0.5 // 0 = sutil/difusa, 1 = marcada/definida

                contactShadow.isEnabled = true
                contactShadow.opacity = 0.45 + t * 0.51         // 0.45 ... 0.96
                contactShadow.blurRadius = 18.0 - t * 11.0      // 18 px (difusa) ... 7 px (definida)
                contactShadow.verticalCompression = 0.16 + t * 0.09 // 0.16 ... 0.25

                if castShadow.isEnabled {
                    let currentX = shadowDirectionXBinding.wrappedValue
                    applyCastProfile(presenceT: t, horizontalX: currentX)
                }
            }
        )
    }

    private func applyCastProfile(presenceT t: Double, horizontalX x: Double) {
        castShadow.opacity = 0.14 + t * 0.21                    // 0.14 ... 0.35 (rango completo del motor)
        castShadow.blurRadius = 38.0 - t * 24.0                 // 38 px (suave) ... 14 px (nítida y visible)
        castShadow.distance = min(max(0.32 + t * 0.36 + abs(x) * 0.34, 0.25), 1.0)
    }
}
