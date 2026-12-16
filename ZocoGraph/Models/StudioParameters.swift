import Foundation
import CoreGraphics

/// Parámetros de la sombra de contacto debajo de la base del producto.
public struct ContactShadowParameters: Equatable, Sendable {
    public var isEnabled: Bool
    /// Opacidad efectiva en el rango recomendado [0.60, 0.80] cuando intensity = 1.0 (ajustable 0.0...1.0).
    public var opacity: Double
    /// Escala vertical de compresión de la base (0.15...0.25 según especificación).
    public var verticalCompression: Double
    /// Desenfoque corto en píxeles de referencia (sobre lienzo 1080px).
    public var blurRadius: Double

    public init(
        isEnabled: Bool = true,
        opacity: Double = 0.60,
        verticalCompression: Double = 0.18,
        blurRadius: Double = 22.0
    ) {
        self.isEnabled = isEnabled
        self.opacity = min(max(opacity, 0.0), 1.0)
        self.verticalCompression = min(max(verticalCompression, 0.15), 0.25)
        self.blurRadius = min(max(blurRadius, 2.0), 50.0)
    }
}

/// Parámetros de la sombra direccional proyectada por la fuente de luz.
public struct CastShadowParameters: Equatable, Sendable {
    public var isEnabled: Bool
    /// Ángulo de luz en grados (0° = luz desde la izquierda proyectando a la derecha,
    /// 90° = luz cenital/superior proyectando hacia abajo en espacio UIKit/SwiftUI).
    public var lightAngleDegrees: Double
    /// Distancia normalizada de proyección [0.0, 1.0].
    public var distance: Double
    /// Suavidad (desenfoque gaussiano amplio) en píxeles de referencia (sobre 1080px).
    public var blurRadius: Double
    /// Opacidad en el rango realista de estudio [0.0, 0.35] (por defecto ~0.22, dentro de 15%–30%).
    public var opacity: Double

    public init(
        isEnabled: Bool = true,
        lightAngleDegrees: Double = 42.0,
        distance: Double = 0.36,
        blurRadius: Double = 40.0,
        opacity: Double = 0.20
    ) {
        self.isEnabled = isEnabled
        self.lightAngleDegrees = lightAngleDegrees.truncatingRemainder(dividingBy: 360.0)
        self.distance = min(max(distance, 0.0), 1.0)
        self.blurRadius = min(max(blurRadius, 8.0), 100.0)
        self.opacity = min(max(opacity, 0.0), 0.35)
    }
}

/// Ajustes de color y armonización de luz aplicados exclusivamente al producto.
public struct ProductLightingParameters: Equatable, Sendable {
    /// Exposición en EV [-2.0, 2.0].
    public var exposure: Double
    /// Contraste multiplicativo [0.5, 1.5] (1.0 = neutro).
    public var contrast: Double
    /// Desplazamiento de temperatura de color en Kelvin [-1500, +1500] respecto a 6500K.
    public var temperatureShift: Double
    /// Intensidad de Light Wrap perimetral [0.0, 0.03] (1%–3% recomendado).
    public var lightWrapIntensity: Double

    public init(
        exposure: Double = 0.0,
        contrast: Double = 1.0,
        temperatureShift: Double = 0.0,
        lightWrapIntensity: Double = 0.02
    ) {
        self.exposure = min(max(exposure, -2.0), 2.0)
        self.contrast = min(max(contrast, 0.5), 1.5)
        self.temperatureShift = min(max(temperatureShift, -1500.0), 1500.0)
        self.lightWrapIntensity = min(max(lightWrapIntensity, 0.0), 0.03)
    }
}

/// Encuadre del producto dentro del lienzo de estudio.
public struct FramingParameters: Equatable, Sendable {
    public var aspectRatio: AspectRatioPreset
    /// Escala relativa del producto [0.35, 1.35].
    public var scale: Double
    /// Margen mínimo normalizado respecto al lado menor del lienzo [0.0, 0.35].
    public var margin: Double
    /// Desplazamiento normalizado en espacio SwiftUI (X derecha +, Y abajo +), rango [-0.5, 0.5].
    public var normalizedOffsetX: Double
    public var normalizedOffsetY: Double

    public init(
        aspectRatio: AspectRatioPreset = .square,
        scale: Double = 1.0,
        margin: Double = 0.18,
        normalizedOffsetX: Double = 0.0,
        normalizedOffsetY: Double = 0.0
    ) {
        self.aspectRatio = aspectRatio
        self.scale = min(max(scale, 0.35), 1.35)
        self.margin = min(max(margin, 0.0), 0.35)
        self.normalizedOffsetX = min(max(normalizedOffsetX, -0.5), 0.5)
        self.normalizedOffsetY = min(max(normalizedOffsetY, -0.5), 0.5)
    }
}

/// Estado completo, inmutable y `Sendable` de todos los parámetros del estudio.
public struct StudioParameters: Equatable, Sendable {
    public var background: BackgroundStyle
    public var contactShadow: ContactShadowParameters
    public var castShadow: CastShadowParameters
    public var lighting: ProductLightingParameters
    public var framing: FramingParameters
    /// Radio de erosión morfológica de la etapa de Alpha Matting (1.0...2.0 px de referencia).
    public var maskErosionRadius: Double

    public init(
        background: BackgroundStyle = .solid(.pureWhite),
        contactShadow: ContactShadowParameters = ContactShadowParameters(),
        castShadow: CastShadowParameters = CastShadowParameters(),
        lighting: ProductLightingParameters = ProductLightingParameters(),
        framing: FramingParameters = FramingParameters(),
        maskErosionRadius: Double = 1.5
    ) {
        self.background = background
        self.contactShadow = contactShadow
        self.castShadow = castShadow
        self.lighting = lighting
        self.framing = framing
        self.maskErosionRadius = min(max(maskErosionRadius, 1.0), 2.0)
    }

    public static let `default` = StudioParameters()
}
