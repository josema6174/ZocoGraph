import SwiftUI

/// Pantalla de inicio sobria de ZocoGraph:
/// presenta el logo oficial y comunica claramente que la app está en fase de demo,
/// sin efectos decorativos artificiales (sin glows, sin sparkles, tipografía Dynamic Type).
public struct WelcomeDemoView: View {
    public let onStart: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hasAppeared = false

    public init(onStart: @escaping () -> Void) {
        self.onStart = onStart
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: 28)

            // Identidad de marca: logo real + nombre + estado demo honesto
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .center, spacing: 14) {
                    Image("ZocoLogo")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 68, height: 68)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(StudioTheme.border, lineWidth: 1)
                        }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("ZocoGraph")
                            .font(.largeTitle.weight(.bold))
                            .foregroundStyle(StudioTheme.textPrimary)

                        ZocoDemoBadge()
                    }
                }

                Text("Fotografía de producto lista para publicar, procesada íntegramente en tu iPhone.")
                    .font(.body)
                    .foregroundStyle(StudioTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 24)

            // Bloque informativo sobrio y directo sobre la fase demo
            demoNoticeSection

            Spacer(minLength: 28)

            // Acción principal con paleta oficial Zoco (#B1C20E)
            VStack(spacing: 12) {
                Button {
                    StudioHaptics.mediumImpact()
                    onStart()
                } label: {
                    HStack(spacing: 8) {
                        Text("Comenzar")
                            .font(.headline)
                        Image(systemName: "arrow.right")
                            .font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(StudioTheme.onAccent)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 52)
                    .background(StudioTheme.accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)

                Text("Zoco · Funciona sin conexión a internet")
                    .font(.footnote)
                    .foregroundStyle(StudioTheme.textMuted)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
            .padding(.bottom, 16)
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(StudioTheme.background.ignoresSafeArea())
        .opacity(hasAppeared || reduceMotion ? 1.0 : 0.0)
        .onAppear {
            if reduceMotion {
                hasAppeared = true
            } else {
                withAnimation(.easeOut(duration: 0.28)) {
                    hasAppeared = true
                }
            }
        }
    }

    private var demoNoticeSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Aplicación en fase de demo")
                .font(.headline)
                .foregroundStyle(StudioTheme.textPrimary)

            Text("Esta versión es una demostración en desarrollo para probar el flujo de captura, recorte y edición de productos. Las herramientas y resultados pueden cambiar antes del lanzamiento.")
                .font(.subheadline)
                .foregroundStyle(StudioTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            Divider()
                .overlay(StudioTheme.border)

            VStack(alignment: .leading, spacing: 10) {
                capabilityRow(icon: "camera", text: "Captura con retícula y nivelador o importa desde tu galería")
                capabilityRow(icon: "rectangle.stack", text: "Fondos, sombras y luz editables en tiempo real")
                capabilityRow(icon: "lock", text: "Todo ocurre en tu dispositivo, sin subir imágenes")
            }
        }
        .padding(18)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(StudioTheme.surface)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(StudioTheme.border, lineWidth: 1)
        }
    }

    private func capabilityRow(icon: String, text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: icon)
                .font(.footnote.weight(.medium))
                .foregroundStyle(StudioTheme.textSecondary)
                .frame(width: 18, alignment: .center)

            Text(text)
                .font(.footnote)
                .foregroundStyle(StudioTheme.textPrimary.opacity(0.90))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
