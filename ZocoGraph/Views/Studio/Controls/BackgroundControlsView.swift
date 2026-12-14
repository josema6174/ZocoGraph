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

    /// Luminancia percibida aproximada `[0, 1]` para armonizar automáticamente el Light Wrap.
    var perceivedLuminance: Double {
        0.2126 * red + 0.7152 * green + 0.0722 * blue
    }
}

private enum BackgroundCategory: String, CaseIterable, Identifiable {
    case studio = "Estudio"
    case gradients = "Degradados"
    case surfaces = "Superficies"

    var id: String { rawValue }
}

/// Pestaña `Fondo` sin scroll vertical:
/// fila de categorías en píldoras + única fila horizontal con muestras grandes y `Sin fondo` fijo primero.
public struct BackgroundControlsView: View {
    @Binding public var style: BackgroundStyle

    @State private var selectedCategory: BackgroundCategory = .studio
    @State private var customColor: Color = .white

    public init(style: Binding<BackgroundStyle>) {
        self._style = style
    }

    public var body: some View {
        VStack(spacing: 16) {
            // Fila superior: píldoras de categoría
            HStack(spacing: 8) {
                ForEach(BackgroundCategory.allCases) { category in
                    StudioPillButton(
                        title: category.rawValue,
                        isSelected: selectedCategory == category
                    ) {
                        selectedCategory = category
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)

            // Fila única horizontal de muestras grandes con `Sin fondo` fijo al inicio
            HStack(spacing: 0) {
                transparentSwatch
                    .padding(.leading, 16)
                    .padding(.trailing, 12)

                Rectangle()
                    .fill(StudioTheme.border)
                    .frame(width: 1, height: 48)
                    .padding(.bottom, 16)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        switch selectedCategory {
                        case .studio:
                            ForEach(BackgroundPreset.solidPresets) { preset in
                                solidSwatch(preset)
                            }
                            customColorSwatch

                        case .gradients:
                            ForEach(BackgroundPreset.gradientPresets) { preset in
                                gradientSwatch(preset)
                            }

                        case .surfaces:
                            ForEach(BackgroundPreset.texturePresets) { preset in
                                surfaceSwatch(preset)
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 2)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        .onAppear {
            syncCategoryWithCurrentStyle()
        }
    }

    private func syncCategoryWithCurrentStyle() {
        switch style {
        case .solid, .transparent:
            selectedCategory = .studio
        case .gradient:
            selectedCategory = .gradients
        case .texture:
            selectedCategory = .surfaces
        }
    }

    private var transparentSwatch: some View {
        let isSelected = style.isTransparent
        return Button {
            StudioHaptics.selection()
            style = .transparent
        } label: {
            VStack(spacing: 6) {
                ZStack {
                    CheckerboardPattern(squareSize: 8)
                        .clipShape(Circle())
                    Image(systemName: "slash.circle")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.black.opacity(0.65))
                }
                .frame(width: 54, height: 54)
                .overlay {
                    Circle()
                        .stroke(
                            isSelected ? StudioTheme.accent : StudioTheme.border,
                            lineWidth: isSelected ? 2.5 : 1
                        )
                }

                Text("Sin fondo")
                    .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? StudioTheme.textPrimary : StudioTheme.textSecondary)
                    .lineLimit(1)
            }
            .frame(width: 60)
        }
        .buttonStyle(.plain)
    }

    private func solidSwatch(_ preset: BackgroundPreset) -> some View {
        let isSelected = (style == preset.style)
        let previewColor: Color = {
            if case .solid(let c) = preset.style { return c.swiftUIColor }
            return .white
        }()

        return Button {
            StudioHaptics.selection()
            style = preset.style
        } label: {
            VStack(spacing: 6) {
                Circle()
                    .fill(previewColor)
                    .frame(width: 54, height: 54)
                    .overlay {
                        Circle()
                            .stroke(
                                isSelected ? Color.white : StudioTheme.border,
                                lineWidth: isSelected ? 2.5 : 1
                            )
                    }
                    .overlay {
                        if isSelected {
                            Circle()
                                .stroke(StudioTheme.background, lineWidth: 2)
                                .padding(2.5)
                        }
                    }

                Text(preset.name)
                    .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? StudioTheme.textPrimary : StudioTheme.textSecondary)
                    .lineLimit(1)
            }
            .frame(width: 64)
        }
        .buttonStyle(.plain)
    }

    private var customColorSwatch: some View {
        VStack(spacing: 6) {
            ZStack {
                Circle()
                    .fill(
                        AngularGradient(
                            colors: [.red, .orange, .yellow, .green, .blue, .purple, .red],
                            center: .center
                        )
                    )
                    .frame(width: 54, height: 54)
                    .overlay {
                        Circle().stroke(StudioTheme.border, lineWidth: 1)
                    }

                ColorPicker("", selection: $customColor, supportsOpacity: false)
                    .labelsHidden()
                    .scaleEffect(1.5)
                    .opacity(0.02)
                    .frame(width: 54, height: 54)
                    .onChange(of: customColor) { _, newColor in
                        style = .solid(StudioColor(swiftUIColor: newColor))
                    }

                Image(systemName: "eyedropper")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.5), radius: 3)
                    .allowsHitTesting(false)
            }

            Text("Otro color")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(StudioTheme.textSecondary)
                .lineLimit(1)
        }
        .frame(width: 64)
    }

    private func gradientSwatch(_ preset: BackgroundPreset) -> some View {
        let isSelected = (style == preset.style)
        let colors: [Color] = {
            if case .gradient(let top, let bottom) = preset.style {
                return [top.swiftUIColor, bottom.swiftUIColor]
            }
            return [.white, .gray]
        }()

        return Button {
            StudioHaptics.selection()
            style = preset.style
        } label: {
            VStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom))
                    .frame(width: 68, height: 54)
                    .overlay {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(
                                isSelected ? StudioTheme.accent : StudioTheme.border,
                                lineWidth: isSelected ? 2.5 : 1
                            )
                    }

                Text(preset.name)
                    .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? StudioTheme.textPrimary : StudioTheme.textSecondary)
                    .lineLimit(1)
            }
            .frame(width: 72)
        }
        .buttonStyle(.plain)
    }

    private func surfaceSwatch(_ preset: BackgroundPreset) -> some View {
        let isSelected = (style == preset.style)
        let kind: SurfaceTextureKind = {
            if case .texture(let k) = preset.style { return k }
            return .marble
        }()

        return Button {
            StudioHaptics.selection()
            style = preset.style
        } label: {
            VStack(spacing: 6) {
                surfacePreviewTile(kind: kind)
                    .frame(width: 78, height: 54)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(
                                isSelected ? StudioTheme.accent : StudioTheme.border,
                                lineWidth: isSelected ? 2.5 : 1
                            )
                    }

                Text(preset.name)
                    .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? StudioTheme.textPrimary : StudioTheme.textSecondary)
                    .lineLimit(1)
            }
            .frame(width: 82)
        }
        .buttonStyle(.plain)
    }

    private func surfacePreviewTile(kind: SurfaceTextureKind) -> some View {
        let base = kind.dominantColor.swiftUIColor
        return ZStack {
            base
            switch kind {
            case .marble:
                LinearGradient(
                    colors: [.white.opacity(0.45), .gray.opacity(0.22), .white.opacity(0.3)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            case .wood:
                LinearGradient(
                    colors: [Color(red: 0.72, green: 0.56, blue: 0.39), Color(red: 0.85, green: 0.72, blue: 0.55)],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            case .concrete:
                LinearGradient(
                    colors: [Color(white: 0.78), Color(white: 0.64)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        }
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
