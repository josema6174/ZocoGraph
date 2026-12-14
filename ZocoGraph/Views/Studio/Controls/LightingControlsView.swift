import SwiftUI

/// Presets de iluminación de un toque orientados a fotografía comercial de producto.
private enum LightingQuickPreset: String, CaseIterable, Identifiable {
    case original = "Original"
    case studio = "Estudio"
    case warm = "Cálida"
    case crisp = "Nítida"
    case soft = "Suave"

    var id: String { rawValue }

    var baseContrast: Double {
        switch self {
        case .original: return 1.0
        case .studio: return 1.08
        case .warm: return 1.04
        case .crisp: return 1.22
        case .soft: return 0.90
        }
    }
}

/// Pestaña `Luz` simplificada (sin scroll vertical ni faders técnicos):
/// 5 presets de un toque + Matriz Cartesiana 2D (`Fría` ↔ `Cálida`, `Tenue` ↔ `Brillante`)
/// con armonización automática de contraste y Light Wrap en segundo plano según el fondo.
public struct LightingControlsView: View {
    @Binding public var lighting: ProductLightingParameters
    @Binding public var maskErosionRadius: Double
    public let backgroundStyle: BackgroundStyle

    @State private var selectedPreset: LightingQuickPreset = .original

    public init(
        lighting: Binding<ProductLightingParameters>,
        maskErosionRadius: Binding<Double>,
        backgroundStyle: BackgroundStyle
    ) {
        self._lighting = lighting
        self._maskErosionRadius = maskErosionRadius
        self.backgroundStyle = backgroundStyle
    }

    public var body: some View {
        VStack(spacing: 10) {
            // Fila superior: 5 presets de un toque
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(LightingQuickPreset.allCases) { preset in
                        StudioPillButton(
                            title: preset.rawValue,
                            isSelected: selectedPreset == preset
                        ) {
                            applyPreset(preset)
                        }
                    }
                }
                .padding(.horizontal, 16)
            }

            // Matriz Touch Cartesiana 2D:
            // - Eje X (Fría ↔ Cálida): temperatura de luz del producto
            // - Eje Y (Tenue ↔ Brillante): exposición + ajuste automático de contraste y Light Wrap
            CartesianTouchPad(
                x: temperatureXBinding,
                y: brightnessYBinding,
                leftLabel: "Fría",
                rightLabel: "Cálida",
                topLabel: "Brillante",
                bottomLabel: "Tenue",
                onReset: {
                    applyPreset(.original)
                }
            )
            .padding(.horizontal, 16)
        }
        .padding(.vertical, 8)
        .onChange(of: backgroundStyle) { _, _ in
            // Mantiene el Light Wrap armonizado automáticamente si cambia el fondo.
            lighting.lightWrapIntensity = automaticLightWrap(for: lighting.exposure)
        }
    }

    // MARK: - Presets y Armonización Automática

    private func applyPreset(_ preset: LightingQuickPreset) {
        selectedPreset = preset
        maskErosionRadius = 1.5

        switch preset {
        case .original:
            lighting = ProductLightingParameters(
                exposure: 0.0,
                contrast: 1.0,
                temperatureShift: 0.0,
                lightWrapIntensity: automaticLightWrap(for: 0.0)
            )
        case .studio:
            lighting = ProductLightingParameters(
                exposure: 0.26,
                contrast: 1.08,
                temperatureShift: 0.0,
                lightWrapIntensity: automaticLightWrap(for: 0.26)
            )
        case .warm:
            lighting = ProductLightingParameters(
                exposure: 0.14,
                contrast: 1.04,
                temperatureShift: 520.0,
                lightWrapIntensity: automaticLightWrap(for: 0.14)
            )
        case .crisp:
            lighting = ProductLightingParameters(
                exposure: 0.12,
                contrast: 1.22,
                temperatureShift: -120.0,
                lightWrapIntensity: automaticLightWrap(for: 0.12)
            )
        case .soft:
            lighting = ProductLightingParameters(
                exposure: 0.20,
                contrast: 0.90,
                temperatureShift: 180.0,
                lightWrapIntensity: automaticLightWrap(for: 0.20)
            )
        }
    }

    /// Calcula internamente el nivel de Light Wrap (`0%–3%`) según la luminosidad del fondo
    /// y la intensidad lumínica actual, integrando bordes sin intervención manual.
    private func automaticLightWrap(for exposure: Double) -> Double {
        guard !backgroundStyle.isTransparent else {
            return 0.0
        }
        let bgLuminance = backgroundStyle.dominantColor.perceivedLuminance
        let brightnessFactor = min(max((exposure + 1.15) / 2.30, 0.0), 1.0)
        // Fondos claros reciben ~2.0%–2.8%; fondos oscuros reciben un borde sutil ~1.2%–1.8%.
        let baseWrap = 0.012 + bgLuminance * 0.012
        return min(max(baseWrap + brightnessFactor * 0.004, 0.010), 0.030)
    }

    // MARK: - Adaptadores Bidireccionales hacia el Motor Existente

    private var temperatureXBinding: Binding<Double> {
        Binding(
            get: {
                min(max(lighting.temperatureShift / 1200.0, -1.0), 1.0)
            },
            set: { newX in
                let clampedX = min(max(newX, -1.0), 1.0)
                lighting.temperatureShift = clampedX * 1200.0
            }
        )
    }

    private var brightnessYBinding: Binding<Double> {
        Binding(
            get: {
                min(max(lighting.exposure / 1.15, -1.0), 1.0)
            },
            set: { newY in
                let clampedY = min(max(newY, -1.0), 1.0)
                let nextExposure = clampedY * 1.15
                lighting.exposure = nextExposure
                // Ajuste proporcional y sutil del contraste alrededor del preset activo
                let nextContrast = selectedPreset.baseContrast + clampedY * 0.10
                lighting.contrast = min(max(nextContrast, 0.75), 1.38)
                lighting.lightWrapIntensity = automaticLightWrap(for: nextExposure)
            }
        )
    }
}
