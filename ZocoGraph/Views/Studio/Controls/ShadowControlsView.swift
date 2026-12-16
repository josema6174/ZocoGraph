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
                opacity: 0.60,
                verticalCompression: 0.18,
                blurRadius: 20.0
            )
            castShadow.isEnabled = false

        case .studio:
            contactShadow = ContactShadowParameters(
                isEnabled: true,
                opacity: 0.62,
                verticalCompression: 0.18,
                blurRadius: 22.0
            )
            castShadow = CastShadowParameters(
                isEnabled: true,
                lightAngleDegrees: 42.0,
                distance: 0.36,
                blurRadius: 40.0,
                opacity: 0.20
            )

        case .floating:
            contactShadow = ContactShadowParameters(
                isEnabled: true,
                opacity: 0.45,
                verticalCompression: 0.24,
                blurRadius: 32.0
            )
            castShadow = CastShadowParameters(
                isEnabled: true,
                lightAngleDegrees: 82.0,
                distance: 0.78,
                blurRadius: 52.0,
                opacity: 0.25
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
                let t = (contactShadow.opacity - 0.38) / 0.47
                return min(max(t * 2.0 - 1.0, -1.0), 1.0)
            },
            set: { newY in
                let clampedY = min(max(newY, -1.0), 1.0)
                let t = (clampedY + 1.0) * 0.5 // 0 = sutil/difusa, 1 = marcada/definida

                contactShadow.isEnabled = true
                contactShadow.opacity = 0.38 + t * 0.47         // 0.38 ... 0.85
                contactShadow.blurRadius = 28.0 - t * 14.0      // 28 px (muy difusa) ... 14 px (suave pero firme)
                contactShadow.verticalCompression = 0.16 + t * 0.08 // 0.16 ... 0.24

                if castShadow.isEnabled {
                    let currentX = shadowDirectionXBinding.wrappedValue
                    applyCastProfile(presenceT: t, horizontalX: currentX)
                }
            }
        )
    }

    private func applyCastProfile(presenceT t: Double, horizontalX x: Double) {
        castShadow.opacity = 0.12 + t * 0.20                    // 0.12 ... 0.32
        castShadow.blurRadius = 48.0 - t * 24.0                 // 48 px (suave) ... 24 px (definida)
        castShadow.distance = min(max(0.24 + t * 0.34 + abs(x) * 0.30, 0.20), 1.0)
    }
}
