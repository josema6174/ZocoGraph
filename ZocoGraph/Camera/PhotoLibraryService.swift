import Foundation
import Photos

/// Servicio dedicado para guardar archivos exportados Full-Res en la Fototeca (`Photos`)
/// sin convertir nunca a `UIImage` (guarda directamente desde el archivo PNG/JPEG en disco).
public actor PhotoLibraryService {

    public init() {}

    public func saveImageFile(at fileURL: URL) async throws {
        let status = await requestAddOnlyAuthorization()
        guard status == .authorized || status == .limited else {
            throw StudioError.photoLibraryPermissionDenied
        }

        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetCreationRequest.creationRequestForAssetFromImage(atFileURL: fileURL)
            }
        } catch {
            throw StudioError.photoSaveFailed(error.localizedDescription)
        }
    }

    private func requestAddOnlyAuthorization() async -> PHAuthorizationStatus {
        let current = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        if current != .notDetermined {
            return current
        }
        return await PHPhotoLibrary.requestAuthorization(for: .addOnly)
    }
}
