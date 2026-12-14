import Foundation

/// Errores explícitos y recuperables de toda la aplicación ZocoGraph.
public enum StudioError: LocalizedError, Sendable, Equatable {
    case metalDeviceUnavailable
    case shaderCompilationFailed(String)
    case cameraPermissionDenied
    case cameraUnavailable
    case cameraConfigurationFailed(String)
    case photoCaptureFailed(String)
    case photoLibraryPermissionDenied
    case invalidImageData
    case segmentationFailed(String)
    case noSubjectDetected
    case maskRefinementFailed
    case renderFailed(String)
    case exportFailed(String)
    case photoSaveFailed(String)

    public var errorDescription: String? {
        switch self {
        case .metalDeviceUnavailable:
            return "No se encontró una GPU Metal compatible en este dispositivo."
        case .shaderCompilationFailed(let detail):
            return "Error al cargar el shader Metal del estudio: \(detail)"
        case .cameraPermissionDenied:
            return "Acceso a la cámara denegado. Habilítalo en Ajustes para fotografiar productos."
        case .cameraUnavailable:
            return "La cámara no está disponible en este dispositivo. Puedes importar una imagen desde la fototeca."
        case .cameraConfigurationFailed(let detail):
            return "No se pudo configurar la sesión de cámara: \(detail)"
        case .photoCaptureFailed(let detail):
            return "No se pudo capturar la fotografía: \(detail)"
        case .photoLibraryPermissionDenied:
            return "Acceso a la fototeca denegado. Habilítalo en Ajustes para guardar imágenes."
        case .invalidImageData:
            return "La imagen seleccionada no es válida o está dañada."
        case .segmentationFailed(let detail):
            return "Error al segmentar el producto con Vision: \(detail)"
        case .noSubjectDetected:
            return "No se detectó un producto principal claro en la imagen. Intenta con mayor contraste frente al fondo."
        case .maskRefinementFailed:
            return "No se pudo refinar el contorno del producto."
        case .renderFailed(let detail):
            return "Error durante el renderizado en GPU: \(detail)"
        case .exportFailed(let detail):
            return "No se pudo generar el archivo de exportación: \(detail)"
        case .photoSaveFailed(let detail):
            return "No se pudo guardar la imagen en la fototeca: \(detail)"
        }
    }

    public var recoverySuggestion: String? {
        switch self {
        case .cameraPermissionDenied, .photoLibraryPermissionDenied:
            return "Abre Ajustes > ZocoGraph y concede el permiso correspondiente."
        case .cameraUnavailable:
            return "Usa el botón de Fototeca para importar una foto de producto."
        case .noSubjectDetected:
            return "Toma otra foto con el producto centrado y buena iluminación."
        default:
            return "Inténtalo de nuevo."
        }
    }
}
