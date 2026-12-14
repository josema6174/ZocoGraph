import SwiftUI

/// Conversión de `StudioColor` ↔ `SwiftUI.Color` exclusivamente en capa de presentación.
extension StudioColor {
    var swiftUIColor: Color {
        Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
    }

    init(swiftUIColor: Color) {
        let uiColor = UIColor(swiftUIColor)
        var r: CGFloat = 1
        var g: CGFloat = 1
        var b: CGFloat = 1
        var a: CGFloat = 1
        if uiColor.getRed(&r, green: &g, blue: &b, alpha: &a) {
            self.init(red: Double(r), green: Double(g), blue: Double(b), alpha: Double(a))
        } else {
            self = .pureWhite
        }
    }
}

/// Controles de fondo: colores sólidos de estudio, degradados, texturas y transparencia.
public struct BackgroundControlsView: View {
    @Binding public var style: BackgroundStyle

    @State private var customColor: Color = .white

    public init(style: Binding<BackgroundStyle>) {
        self._style = style
    }

    public var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                sectionHeader("Colores de Estudio")
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        transparentChip

                        ForEach(BackgroundPreset.solidPresets) { preset in
                            solidChip(preset)
                        }

                        ColorPicker("", selection: $customColor, supportsOpacity: false)
                            .labelsHidden()
                            .frame(width: 44, height: 44)
                            .background(Color.white.opacity(0.08), in: Circle())
                            .onChange(of: customColor) { _, newColor in
                                style = .solid(StudioColor(swiftUIColor: newColor))
                            }
                    }
                    .padding(.vertical, 2)
                }

                sectionHeader("Degradados Suaves")
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(BackgroundPreset.gradientPresets) { preset in
                            gradientChip(preset)
                        }
                    }
                    .padding(.vertical, 2)
                }

                sectionHeader("Superficies de Estudio")
                HStack(spacing: 10) {
                    ForEach(BackgroundPreset.texturePresets) { preset in
                        textureChip(preset)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.white.opacity(0.65))
            .textCase(.uppercase)
    }

    private var transparentChip: some View {
        let isSelected = style.isTransparent
        return Button {
            style = .transparent
        } label: {
            VStack(spacing: 4) {
                ZStack {
                    CheckerboardPattern(squareSize: 7)
                        .clipShape(Circle())
                    Image(systemName: "checkerboard.rectangle")
                        .font(.caption)
                        .foregroundStyle(.black.opacity(0.75))
                }
                .frame(width: 44, height: 44)
                .overlay {
                    Circle().stroke(isSelected ? Color.white : Color.white.opacity(0.25), lineWidth: isSelected ? 2.5 : 1)
                }

                Text("Sin fondo")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(isSelected ? 1.0 : 0.7))
            }
        }
        .buttonStyle(.plain)
    }

    private func solidChip(_ preset: BackgroundPreset) -> some View {
        let isSelected = (style == preset.style)
        let previewColor: Color = {
            if case .solid(let c) = preset.style { return c.swiftUIColor }
            return .white
        }()

        return Button {
            style = preset.style
        } label: {
            VStack(spacing: 4) {
                Circle()
                    .fill(previewColor)
                    .frame(width: 44, height: 44)
                    .overlay {
                        Circle().stroke(isSelected ? Color.accentColor : Color.white.opacity(0.25), lineWidth: isSelected ? 2.5 : 1)
                    }
                Text(preset.name)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(isSelected ? 1.0 : 0.7))
                    .lineLimit(1)
            }
            .frame(width: 62)
        }
        .buttonStyle(.plain)
    }

    private func gradientChip(_ preset: BackgroundPreset) -> some View {
        let isSelected = (style == preset.style)
        let colors: [Color] = {
            if case .gradient(let top, let bottom) = preset.style {
                return [top.swiftUIColor, bottom.swiftUIColor]
            }
            return [.white, .gray]
        }()

        return Button {
            style = preset.style
        } label: {
            VStack(spacing: 4) {
                RoundedRectangle(cornerRadius: 12)
                    .fill(LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom))
                    .frame(width: 66, height: 44)
                    .overlay {
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(isSelected ? Color.accentColor : Color.white.opacity(0.22), lineWidth: isSelected ? 2.5 : 1)
                    }
                Text(preset.name)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(isSelected ? 1.0 : 0.7))
            }
        }
        .buttonStyle(.plain)
    }

    private func textureChip(_ preset: BackgroundPreset) -> some View {
        let isSelected = (style == preset.style)
        let tint = preset.style.dominantColor.swiftUIColor

        return Button {
            style = preset.style
        } label: {
            HStack(spacing: 8) {
                Circle()
                    .fill(tint)
                    .frame(width: 24, height: 24)
                    .overlay {
                        Circle().stroke(Color.white.opacity(0.3), lineWidth: 1)
                    }
                Text(preset.name)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.white)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .padding(.horizontal, 10)
            .background(
                RoundedRectangle(cornerRadius: 12)
                    .fill(isSelected ? Color.white.opacity(0.20) : Color.white.opacity(0.08))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .stroke(isSelected ? Color.accentColor : Color.clear, lineWidth: 1.5)
            }
        }
        .buttonStyle(.plain)
    }
}

/// Patrón ajedrezado ligero para indicar transparencia en SwiftUI.
public struct CheckerboardPattern: View {
    public let squareSize: CGFloat

    public init(squareSize: CGFloat = 12) {
        self.squareSize = squareSize
    }

    public var body: some View {
        Canvas { context, size in
            let rows = Int(ceil(size.height / squareSize))
            let cols = Int(ceil(size.width / squareSize))
            let light = Color(white: 0.88)
            let dark = Color(white: 0.74)

            for row in 0..<rows {
                for col in 0..<cols {
                    let rect = CGRect(
                        x: CGFloat(col) * squareSize,
                        y: CGFloat(row) * squareSize,
                        width: squareSize,
                        height: squareSize
                    )
                    let isEven = (row + col).isMultiple(of: 2)
                    context.fill(Path(rect), with: .color(isEven ? light : dark))
                }
            }
        }
    }
}
