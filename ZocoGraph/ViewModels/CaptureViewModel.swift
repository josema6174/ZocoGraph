import Foundation
import Observation
import PhotosUI
import SwiftUI
@preconcurrency import AVFoundation

/// Estado de disponibilidad de la cámara para ofrecer una UX clara y recuperable.
public enum CameraAvailabilityState: Equatable, Sendable {
    case idle
    case ready
    case permissionDenied
    case unavailable
    case failed(String)
}

/// ViewModel de captura e importación (`@Observable`, `@MainActor`).
/// Coordina `CameraService`, `MotionLevelService` y `PhotosPicker` sin bloquear el hilo principal.
@Observable
@MainActor
public final class CaptureViewModel {

    public var cameraState: CameraAvailabilityState = .idle
    public var flashMode: CameraFlashMode = .auto
    public var showGrid: Bool = true
    public var showLeveler: Bool = true
    public var levelReading: DeviceLevelReading = .neutral
    public var isCapturing: Bool = false
    public var isImporting: Bool = false
    public var activeError: StudioError?

    public let cameraService: CameraService
    private let motionService: MotionLevelService

    public init(
        cameraService: CameraService = CameraService(),
        motionService: MotionLevelService = MotionLevelService()
    ) {
        self.cameraService = cameraService
        self.motionService = motionService
    }

    public var captureSession: AVCaptureSession {
        cameraService.session
    }

    public func onAppear() async {
        startMotionUpdates()
        await setupAndStartCamera()
    }

    public func onDisappear() {
        cameraService.stopRunning()
        motionService.stopUpdates()
    }

    public func setupAndStartCamera() async {
        do {
            try await cameraService.configureSession()
            cameraService.startRunning()
            cameraState = .ready
            activeError = nil
        } catch let error as StudioError {
            handleCameraError(error)
        } catch {
            handleCameraError(.cameraConfigurationFailed(error.localizedDescription))
        }
    }

    public func cycleFlashMode() {
        flashMode = flashMode.next
    }

    public func focus(at devicePoint: CGPoint) {
        cameraService.focus(at: devicePoint)
    }

    public func capturePhoto(onCaptured: @escaping (Data) -> Void) async {
        guard !isCapturing, cameraState == .ready else { return }
        isCapturing = true
        activeError = nil
        defer { isCapturing = false }

        do {
            let photoData = try await cameraService.capturePhoto(flashMode: flashMode)
            onCaptured(photoData)
        } catch let error as StudioError {
            activeError = error
        } catch {
            activeError = .photoCaptureFailed(error.localizedDescription)
        }
    }

    public func importPhoto(
        from item: PhotosPickerItem?,
        onImported: @escaping (Data) -> Void
    ) async {
        guard let item else { return }
        isImporting = true
        activeError = nil
        defer { isImporting = false }

        do {
            guard let data = try await item.loadTransferable(type: Data.self), !data.isEmpty else {
                activeError = .invalidImageData
                return
            }
            onImported(data)
        } catch {
            activeError = .invalidImageData
        }
    }

    public func dismissError() {
        activeError = nil
    }

    private func startMotionUpdates() {
        motionService.startUpdates { [weak self] reading in
            Task { @MainActor [weak self] in
                self?.levelReading = reading
            }
        }
    }

    private func handleCameraError(_ error: StudioError) {
        switch error {
        case .cameraPermissionDenied:
            cameraState = .permissionDenied
        case .cameraUnavailable:
            cameraState = .unavailable
        default:
            cameraState = .failed(error.localizedDescription)
        }
    }
}
