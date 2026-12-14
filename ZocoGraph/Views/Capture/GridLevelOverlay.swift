import SwiftUI

/// Retícula de encuadre (regla de tercios) y nivelador de horizonte en tiempo real.
public struct GridLevelOverlay: View {
    public let showGrid: Bool
    public let showLeveler: Bool
    public let reading: DeviceLevelReading

    public init(showGrid: Bool, showLeveler: Bool, reading: DeviceLevelReading) {
        self.showGrid = showGrid
        self.showLeveler = showLeveler
        self.reading = reading
    }

    public var body: some View {
        GeometryReader { geometry in
            ZStack {
                if showGrid {
                    thirdsGrid(size: geometry.size)
                }
                if showLeveler {
                    horizonLevelIndicator(size: geometry.size)
                }
            }
        }
        .allowsHitTesting(false)
    }

    private func thirdsGrid(size: CGSize) -> some View {
        Path { path in
            let thirdW = size.width / 3.0
            let thirdH = size.height / 3.0

            // Líneas verticales
            path.move(to: CGPoint(x: thirdW, y: 0))
            path.addLine(to: CGPoint(x: thirdW, y: size.height))
            path.move(to: CGPoint(x: thirdW * 2.0, y: 0))
            path.addLine(to: CGPoint(x: thirdW * 2.0, y: size.height))

            // Líneas horizontales
            path.move(to: CGPoint(x: 0, y: thirdH))
            path.addLine(to: CGPoint(x: size.width, y: thirdH))
            path.move(to: CGPoint(x: 0, y: thirdH * 2.0))
            path.addLine(to: CGPoint(x: size.width, y: thirdH * 2.0))
        }
        .stroke(Color.white.opacity(0.28), lineWidth: 0.75)
    }

    private func horizonLevelIndicator(size: CGSize) -> some View {
        let isLevel = reading.isHorizonLevel || reading.isFlatLayLevel
        let accentColor: Color = isLevel ? StudioTheme.accent : StudioTheme.textPrimary.opacity(0.85)

        return ZStack {
            // Referencia fija horizontal
            HStack(spacing: 48) {
                Rectangle()
                    .fill(Color.white.opacity(0.45))
                    .frame(width: 24, height: 1.5)
                Rectangle()
                    .fill(Color.white.opacity(0.45))
                    .frame(width: 24, height: 1.5)
            }

            // Barra dinámica inclinada según el giroscopio/acelerómetro
            Capsule()
                .fill(accentColor)
                .frame(width: 72, height: 2.5)
                .rotationEffect(.degrees(-reading.rollDegrees))
                .animation(.linear(duration: 0.05), value: reading.rollDegrees)

            // Indicador numérico de ángulo
            Text(String(format: "%.1f°", abs(reading.rollDegrees)))
                .font(.caption2.monospacedDigit().weight(.semibold))
                .foregroundStyle(accentColor)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(.black.opacity(0.45), in: Capsule())
                .offset(y: 26)
        }
        .position(x: size.width * 0.5, y: size.height * 0.5)
    }
}
