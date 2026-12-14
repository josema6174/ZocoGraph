import SwiftUI
import UIKit

/// Matriz Touch Cartesiana 2D reutilizable para ajustes rápidos con una mano y sin jerga técnica.
///
/// Convención de coordenadas del pad:
/// - `x` en `[-1.0, +1.0]`: `-1` = borde izquierdo, `0` = eje central, `+1` = borde derecho.
/// - `y` en `[-1.0, +1.0]`: `-1` = borde inferior, `0` = eje central, `+1` = borde superior.
///   (En SwiftUI el eje Y crece hacia abajo, por lo que al traducir de posición táctil a `y`
///   se invierte verticalmente: `y = 1.0 - 2.0 * normalizedTouchY`).
public struct CartesianTouchPad: View {
    @Binding public var x: Double
    @Binding public var y: Double

    public let leftLabel: String
    public let rightLabel: String
    public let topLabel: String
    public let bottomLabel: String
    public var isDimmed: Bool = false
    public var onInteractStart: (() -> Void)? = nil
    public var onReset: (() -> Void)? = nil

    @State private var isDragging = false
    @State private var wasNearCenterX = true
    @State private var wasNearCenterY = true

    private let horizontalInset: CGFloat = 18
    private let verticalInset: CGFloat = 18
    private let axisSnapThreshold: Double = 0.045

    public init(
        x: Binding<Double>,
        y: Binding<Double>,
        leftLabel: String,
        rightLabel: String,
        topLabel: String,
        bottomLabel: String,
        isDimmed: Bool = false,
        onInteractStart: (() -> Void)? = nil,
        onReset: (() -> Void)? = nil
    ) {
        self._x = x
        self._y = y
        self.leftLabel = leftLabel
        self.rightLabel = rightLabel
        self.topLabel = topLabel
        self.bottomLabel = bottomLabel
        self.isDimmed = isDimmed
        self.onInteractStart = onInteractStart
        self.onReset = onReset
    }

    public var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let activeWidth = max(size.width - horizontalInset * 2, 1)
            let activeHeight = max(size.height - verticalInset * 2, 1)

            // Conversión de coordenadas lógicas (x ∈ [-1, 1], y ∈ [-1, 1] arriba +)
            // a coordenadas de vista SwiftUI (origen superior-izquierdo, Y abajo +).
            let clampedX = min(max(x, -1.0), 1.0)
            let clampedY = min(max(y, -1.0), 1.0)
            let puckX = horizontalInset + CGFloat((clampedX + 1.0) * 0.5) * activeWidth
            let puckY = verticalInset + CGFloat((1.0 - clampedY) * 0.5) * activeHeight

            ZStack {
                // Fondo oscuro del pad (#161618)
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(StudioTheme.surface)

                // Grilla fina de referencia y ejes centrales cruzados
                referenceGrid(size: size)

                // Brillo sutil lima Zoco bajo el selector para respuesta visual inmediata
                if !isDimmed {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    StudioTheme.accent.opacity(isDragging ? 0.30 : 0.16),
                                    Color.clear
                                ],
                                center: .center,
                                startRadius: 4,
                                endRadius: 44
                            )
                        )
                        .frame(width: 88, height: 88)
                        .position(x: puckX, y: puckY)
                        .allowsHitTesting(false)
                }

                // Etiquetas semánticas mínimas en los bordes (cero números ni unidades)
                edgeLabels(clampedX: clampedX, clampedY: clampedY)

                // Selector circular arrastrable (puck)
                puckView
                    .position(x: puckX, y: puckY)
                    .opacity(isDimmed ? 0.35 : 1.0)
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(
                        isDragging ? StudioTheme.accentBorder : StudioTheme.border,
                        lineWidth: 1
                    )
            }
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if !isDragging {
                            isDragging = true
                            onInteractStart?()
                        }
                        updateCoordinates(
                            location: value.location,
                            activeWidth: activeWidth,
                            activeHeight: activeHeight
                        )
                    }
                    .onEnded { _ in
                        isDragging = false
                    }
            )
            .simultaneousGesture(
                TapGesture(count: 2)
                    .onEnded {
                        resetToCenter()
                    }
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(leftLabel) a \(rightLabel), \(bottomLabel) a \(topLabel)")
            .accessibilityHint("Arrastra para ajustar o toca dos veces para centrar")
        }
    }

    private func referenceGrid(size: CGSize) -> some View {
        Canvas { context, canvasSize in
            let columns = 6
            let rows = 4

            var gridPath = Path()
            for col in 1..<columns where col != columns / 2 {
                let px = canvasSize.width * CGFloat(col) / CGFloat(columns)
                gridPath.move(to: CGPoint(x: px, y: 8))
                gridPath.addLine(to: CGPoint(x: px, y: canvasSize.height - 8))
            }
            for row in 1..<rows where row != rows / 2 {
                let py = canvasSize.height * CGFloat(row) / CGFloat(rows)
                gridPath.move(to: CGPoint(x: 8, y: py))
                gridPath.addLine(to: CGPoint(x: canvasSize.width - 8, y: py))
            }
            context.stroke(gridPath, with: .color(Color.white.opacity(0.04)), lineWidth: 0.75)

            // Ejes centrales cruzados discretos
            let midX = canvasSize.width * 0.5
            let midY = canvasSize.height * 0.5
            var axisPath = Path()
            axisPath.move(to: CGPoint(x: midX, y: 10))
            axisPath.addLine(to: CGPoint(x: midX, y: canvasSize.height - 10))
            axisPath.move(to: CGPoint(x: 10, y: midY))
            axisPath.addLine(to: CGPoint(x: canvasSize.width - 10, y: midY))
            context.stroke(axisPath, with: .color(Color.white.opacity(0.11)), lineWidth: 1)

            // Punto discreto de origen (0, 0)
            let originDot = CGRect(x: midX - 2.5, y: midY - 2.5, width: 5, height: 5)
            context.fill(Path(ellipseIn: originDot), with: .color(Color.white.opacity(0.24)))
        }
        .allowsHitTesting(false)
    }

    private func edgeLabels(clampedX: Double, clampedY: Double) -> some View {
        ZStack {
            // Superior
            VStack {
                Text(topLabel)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(labelColor(intensity: max(0, clampedY)))
                    .padding(.top, 6)
                Spacer()
                Text(bottomLabel)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(labelColor(intensity: max(0, -clampedY)))
                    .padding(.bottom, 6)
            }

            // Izquierda y derecha
            HStack {
                Text(leftLabel)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(labelColor(intensity: max(0, -clampedX)))
                    .padding(.leading, 10)
                Spacer()
                Text(rightLabel)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(labelColor(intensity: max(0, clampedX)))
                    .padding(.trailing, 10)
            }
        }
        .allowsHitTesting(false)
    }

    private func labelColor(intensity: Double) -> Color {
        if isDimmed {
            return StudioTheme.textMuted.opacity(0.45)
        }
        if intensity > 0.25 {
            return StudioTheme.accentBright.opacity(min(0.65 + intensity * 0.35, 1.0))
        }
        return StudioTheme.textSecondary.opacity(0.72)
    }

    private var puckView: some View {
        ZStack {
            Circle()
                .fill(StudioTheme.accent.opacity(isDragging ? 0.34 : 0.22))
                .frame(width: isDragging ? 36 : 28, height: isDragging ? 36 : 28)

            Circle()
                .fill(StudioTheme.accent)
                .frame(width: isDragging ? 18 : 16, height: isDragging ? 18 : 16)
                .overlay {
                    Circle()
                        .stroke(StudioTheme.onAccent.opacity(0.25), lineWidth: 1)
                }
                .shadow(color: .black.opacity(0.45), radius: 5, y: 2)
        }
        .animation(.spring(response: 0.22, dampingFraction: 0.78), value: isDragging)
    }

    private func updateCoordinates(
        location: CGPoint,
        activeWidth: CGFloat,
        activeHeight: CGFloat
    ) {
        let normX = (location.x - horizontalInset) / activeWidth
        let normY = (location.y - verticalInset) / activeHeight

        // Conversión SwiftUI (+Y abajo) → eje cartesiano del pad (+Y arriba).
        var nextX = min(max(Double(normX) * 2.0 - 1.0, -1.0), 1.0)
        var nextY = min(max(1.0 - Double(normY) * 2.0, -1.0), 1.0)

        let isNearCenterX = abs(nextX) <= axisSnapThreshold
        let isNearCenterY = abs(nextY) <= axisSnapThreshold

        if isNearCenterX {
            nextX = 0.0
            if !wasNearCenterX {
                StudioHaptics.lightImpact()
            }
        }
        if isNearCenterY {
            nextY = 0.0
            if !wasNearCenterY {
                StudioHaptics.lightImpact()
            }
        }

        wasNearCenterX = isNearCenterX
        wasNearCenterY = isNearCenterY

        x = nextX
        y = nextY
    }

    private func resetToCenter() {
        StudioHaptics.mediumImpact()
        wasNearCenterX = true
        wasNearCenterY = true
        withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
            x = 0.0
            y = 0.0
        }
        onReset?()
    }
}
