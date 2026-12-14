import SwiftUI

/// Pantalla de inicio de ZocoGraph alineada a la identidad visual de Zoco Pagos / Zoco Tickets.
/// Presenta el logo oficial de la app e informa claramente que se encuentra en fase de demo.
public struct WelcomeDemoView: View {
    public let onStart: () -> Void

    @State private var appearAnimated = false

    public init(onStart: @escaping () -> Void) {
        self.onStart = onStart
    }

    public var body: some View {
        ZStack {
            // Fondo oscuro Zoco con sutil resplandor cenital lima (#B1C20E)
            StudioTheme.background
                .ignoresSafeArea()

            RadialGradient(
                colors: [
                    StudioTheme.accent.opacity(0.16),
                    StudioTheme.background.opacity(0.0)
                ],
                center: .top,
                startRadius: 20,
                endRadius: 360
            )
            .ignoresSafeArea()

            VStack(spacing: 0) {
                Spacer(minLength: 24)

                // Logo oficial + insignia de fase demo
                VStack(spacing: 16) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 28, style: .continuous)
                            .fill(StudioTheme.accentGlow)
                            .frame(width: 120, height: 120)
                            .blur(radius: 18)

                        Image("ZocoLogo")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 104, height: 104)
                            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 24, style: .continuous)
                                    .stroke(StudioTheme.accentBorder, lineWidth: 1.25)
                            }
                            .shadow(color: .black.opacity(0.45), radius: 18, y: 8)
                    }
                    .scaleEffect(appearAnimated ? 1.0 : 0.92)
                    .opacity(appearAnimated ? 1.0 : 0.0)

                    ZocoDemoBadge()

                    VStack(spacing: 8) {
                        Text("ZocoGraph")
                            .font(.system(size: 32, weight: .bold))
                            .tracking(-0.4)
                            .foregroundStyle(StudioTheme.textPrimary)

                        Text("Fotos de producto con calidad de estudio, listas para vender en segundos.")
                            .font(.system(size: 15, weight: .regular))
                            .foregroundStyle(StudioTheme.textSecondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 12)
                    }
                }

                Spacer(minLength: 24)

                // Tarjeta glass informativa de fase demo (estilo tarjetas Zoco Pagos / Zoco Tickets)
                demoNoticeCard
                    .opacity(appearAnimated ? 1.0 : 0.0)
                    .offset(y: appearAnimated ? 0 : 12)

                Spacer(minLength: 24)

                // CTA principal verde lima Zoco (#B1C20E)
                VStack(spacing: 12) {
                    Button {
                        StudioHaptics.mediumImpact()
                        onStart()
                    } label: {
                        HStack(spacing: 8) {
                            Text("Comenzar Demo")
                                .font(.system(size: 16, weight: .bold))
                            Image(systemName: "arrow.right")
                                .font(.system(size: 15, weight: .bold))
                        }
                        .foregroundStyle(StudioTheme.onAccent)
                        .frame(maxWidth: .infinity)
                        .frame(height: 54)
                        .background(StudioTheme.accent, in: Capsule())
                        .shadow(color: StudioTheme.accent.opacity(0.28), radius: 14, y: 6)
                    }
                    .buttonStyle(.plain)

                    Text("Ecosistema ZOCO · Procesamiento 100% en tu dispositivo")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(StudioTheme.textMuted)
                }
                .padding(.bottom, 12)
            }
            .padding(.horizontal, 22)
        }
        .onAppear {
            withAnimation(.easeOut(duration: 0.45)) {
                appearAnimated = true
            }
        }
    }

    private var demoNoticeCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(StudioTheme.accent)
                Text("Aplicación en fase de demo")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(StudioTheme.textPrimary)
            }

            Text("Esta versión se encuentra actualmente en fase de demo para pruebas y validación visual. Algunas funciones pueden evolucionar antes del lanzamiento final.")
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(StudioTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            Rectangle()
                .fill(StudioTheme.border)
                .frame(height: 1)

            VStack(alignment: .leading, spacing: 10) {
                featureRow(
                    icon: "wand.and.stars",
                    text: "Recorte automático del fondo en un toque"
                )
                featureRow(
                    icon: "sun.max.fill",
                    text: "Fondos, sombras y luz de estudio en tiempo real"
                )
                featureRow(
                    icon: "lock.shield.fill",
                    text: "100% offline: tus fotos no salen de tu teléfono"
                )
            }
        }
        .padding(18)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(StudioTheme.surface)
                .overlay {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(StudioTheme.glassHighlight)
                }
        )
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(StudioTheme.border, lineWidth: 1)
        }
    }

    private func featureRow(icon: String, text: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(StudioTheme.accent)
                .frame(width: 24, height: 24)
                .background(StudioTheme.accent.opacity(0.14), in: Circle())

            Text(text)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(StudioTheme.textPrimary.opacity(0.90))
        }
    }
}
