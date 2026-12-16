#include <CoreImage/CoreImage.h>
#include <metal_stdlib>

using namespace metal;

extern "C" {
namespace coreimage {

/// Shader Metal personalizado de Light Wrap para ZocoGraph.
///
/// Mezcla entre 0% y 3% (rango recomendado 1%–3% según AGENTS.md) del color dominante
/// del fondo exclusivamente en los píxeles perimetrales de la máscara del producto,
/// usando un muestreo suave de doble anillo para una caída orgánica sin bandas.
///
/// Sistema de coordenadas:
/// - `dest.coord()` y `sampler.coord()` operan en el espacio de trabajo de CoreImage
///   (origen inferior-izquierdo, eje Y ascendente).
float4 lightWrapKernel(
    sampler subject,
    sampler mask,
    float4 backgroundColor,
    float wrapWidth,
    float intensity,
    destination dest
) {
    float2 coord = dest.coord();
    float4 src = subject.sample(subject.transform(coord));
    float centerAlpha = clamp(mask.sample(mask.transform(coord)).r, 0.0f, 1.0f);

    // Píxeles completamente fuera de la máscara se devuelven intactos.
    if (centerAlpha <= 0.001f || intensity <= 0.0001f || wrapWidth <= 0.01f) {
        return src;
    }

    const float diag = 0.70710678f;
    float2 offsets[8] = {
        float2( 1.0f,  0.0f),
        float2(-1.0f,  0.0f),
        float2( 0.0f,  1.0f),
        float2( 0.0f, -1.0f),
        float2( diag,  diag),
        float2(-diag,  diag),
        float2( diag, -diag),
        float2(-diag, -diag)
    };

    // Doble anillo concéntrico (0.5x y 1.0x wrapWidth) para una transición perimetral suave.
    float innerSum = 0.0f;
    float outerSum = 0.0f;
    float halfWidth = wrapWidth * 0.5f;

    for (int i = 0; i < 8; i++) {
        float2 innerCoord = coord + offsets[i] * halfWidth;
        float2 outerCoord = coord + offsets[i] * wrapWidth;
        innerSum += clamp(mask.sample(mask.transform(innerCoord)).r, 0.0f, 1.0f);
        outerSum += clamp(mask.sample(mask.transform(outerCoord)).r, 0.0f, 1.0f);
    }

    float avgNeighborAlpha = (innerSum * 0.6f + outerSum * 0.4f) * 0.125f;

    // `edgeFactor` es máximo exclusivamente en el perímetro exterior del sujeto.
    float edgeFactor = clamp((1.0f - avgNeighborAlpha) * centerAlpha, 0.0f, 1.0f);

    // Mezcla sutil acotada al 3% máximo según especificación.
    float blendWeight = clamp(intensity, 0.0f, 0.03f) * edgeFactor;

    // Trabajar en RGB no premultiplicado para evitar oscurecimiento en bordes semitransparentes.
    float safeAlpha = max(src.a, 0.0001f);
    float3 unpremulRGB = src.rgb / safeAlpha;
    float3 wrappedRGB = mix(unpremulRGB, backgroundColor.rgb, blendWeight);

    return float4(wrappedRGB * src.a, src.a);
}

} // namespace coreimage
} // extern "C"
