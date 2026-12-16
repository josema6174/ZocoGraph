import Foundation
@preconcurrency import AVFoundation

/// Modo de flash configurable en la cámara de estudio.
public enum CameraFlashMode: String, CaseIterable, Sendable {
    case off
    case auto
    case on

    public var avFlashMode: AVCaptureDevice.FlashMode {
        switch self {
        case .off: return .off
        case .auto: return .auto
        case .on: return .on
        }
    }

    public var iconName: String {
        switch self {
        case .off: return "bolt.slash.fill"
        case .auto: return "bolt.badge.automatic.fill"
        case .on: return "bolt.fill"
        }
    }

    public var next: CameraFlashMode {
        switch self {
        case .off: return .auto
        case .auto: return .on
        case .on: return .off
        }
    }
}

/// Servicio nativo de cámara sobre `AVFoundation`, aislado de la UI.
///
/// Toda operación sobre `AVCaptureSession` se serializa en su propia cola dedicada
/// para no bloquear el hilo principal y respetar concurrencia estricta de Swift 6.
public final class CameraService: NSObject, @unchecked Sendable {
    public let session = AVCaptureSession()

    private let sessionQueue = DispatchQueue(label: "com.zocograph.camera.session", qos: .userInitiated)
    private let photoOutput = AVCapturePhotoOutput()
    private var videoInput: AVCaptureDeviceInput?
    private var isConfigured = false

    private let captureLock = NSLock()
    private var activePhotoContinuation: CheckedContinuation<Data, Error>?

    public override init() {
        super.init()
    }

    /// Verifica y solicita permiso de cámara con manejo explícito de denegación.
    public func ensureAuthorization() async throws {
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        switch status {
        case .authorized:
            return
        case .notDetermined:
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            if !granted {
                throw StudioError.cameraPermissionDenied
            }
        case .denied, .restricted:
            throw StudioError.cameraPermissionDenied
        @unknown default:
            throw StudioError.cameraPermissionDenied
        }
    }

    /// Configura la cámara trasera con preset `.photo` y máxima calidad de captura.
    public func configureSession() async throws {
        try await ensureAuthorization()

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            sessionQueue.async { [weak self] in
                guard let self else {
                    continuation.resume(throwing: StudioError.cameraUnavailable)
                    return
                }

                if self.isConfigured {
                    continuation.resume()
                    return
                }

                guard let camera = AVCaptureDevice.default(
                    .builtInWideAngleCamera,
                    for: .video,
                    position: .back
                ) ?? AVCaptureDevice.default(for: .video) else {
                    continuation.resume(throwing: StudioError.cameraUnavailable)
                    return
                }

                self.session.beginConfiguration()
                defer { self.session.commitConfiguration() }

                self.session.sessionPreset = .photo

                do {
                    let input = try AVCaptureDeviceInput(device: camera)
                    guard self.session.canAddInput(input) else {
                        continuation.resume(
                            throwing: StudioError.cameraConfigurationFailed("No se pudo adjuntar la entrada de video.")
                        )
                        return
                    }
                    self.session.addInput(input)
                    self.videoInput = input
                } catch {
                    continuation.resume(
                        throwing: StudioError.cameraConfigurationFailed(error.localizedDescription)
                    )
                    return
                }

                guard self.session.canAddOutput(self.photoOutput) else {
                    continuation.resume(
                        throwing: StudioError.cameraConfigurationFailed("No se pudo adjuntar la salida fotográfica.")
                    )
                    return
                }
                self.session.addOutput(self.photoOutput)
                self.photoOutput.maxPhotoQualityPrioritization = .quality
                self.isConfigured = true
                continuation.resume()
            }
        }
    }

    public func startRunning() {
        sessionQueue.async { [weak self] in
            guard let self, self.isConfigured, !self.session.isRunning else { return }
            self.session.startRunning()
        }
    }

    public func stopRunning() {
        sessionQueue.async { [weak self] in
            guard let self, self.session.isRunning else { return }
            self.session.stopRunning()
        }
    }

    /// Enfoca y ajusta exposición en el punto normalizado `(0...1, 0...1)` de la vista de cámara.
    ///
    /// Conversión de coordenadas:
    /// - `AVCaptureVideoPreviewLayer.captureDevicePointConverted(fromLayerPoint:)` convierte
    ///   el punto de toque en coordenadas UIKit (origen superior-izquierdo) al sistema del sensor
    ///   de cámara (`devicePoint`).
    public func focus(at devicePoint: CGPoint) {
        sessionQueue.async { [weak self] in
            guard let device = self?.videoInput?.device else { return }
            do {
                try device.lockForConfiguration()
                defer { device.unlockForConfiguration() }

                if device.isFocusPointOfInterestSupported {
                    device.focusPointOfInterest = devicePoint
                    if device.isFocusModeSupported(.autoFocus) {
                        device.focusMode = .autoFocus
                    }
                }
                if device.isExposurePointOfInterestSupported {
                    device.exposurePointOfInterest = devicePoint
                    if device.isExposureModeSupported(.autoExpose) {
                        device.exposureMode = .autoExpose
                    }
                }
            } catch {
                // Fallo no fatal al enfocar; no interrumpimos la sesión activa.
            }
        }
    }

    /// Captura una fotografía de máxima resolución preservando todos sus metadatos EXIF
    /// para la Etapa 1 (`OrientationNormalizer`) del pipeline.
    public func capturePhoto(flashMode: CameraFlashMode) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            sessionQueue.async { [weak self] in
                guard let self else {
                    continuation.resume(throwing: StudioError.cameraUnavailable)
                    return
                }
                guard self.isConfigured, self.session.isRunning else {
                    continuation.resume(
                        throwing: StudioError.photoCaptureFailed("La sesión de cámara no está activa.")
                    )
                    return
                }

                self.captureLock.lock()
                if self.activePhotoContinuation != nil {
                    self.captureLock.unlock()
                    continuation.resume(
                        throwing: StudioError.photoCaptureFailed("Ya hay una captura en progreso.")
                    )
                    return
                }
                self.activePhotoContinuation = continuation
                self.captureLock.unlock()

                // La app opera en orientación vertical (Portrait); en iOS 17+ el sensor trasero
                // entrega 0° (landscape) por defecto salvo que fijemos 90° en la conexión de captura
                // para que el EXIF/archivo resultante quede correctamente vertical.
                if let connection = self.photoOutput.connection(with: .video),
                   connection.isVideoRotationAngleSupported(90) {
                    connection.videoRotationAngle = 90
                }

                let settings = AVCapturePhotoSettings()
                settings.photoQualityPrioritization = .quality

                if self.photoOutput.supportedFlashModes.contains(flashMode.avFlashMode) {
                    settings.flashMode = flashMode.avFlashMode
                }

                self.photoOutput.capturePhoto(with: settings, delegate: self)
            }
        }
    }
}

extension CameraService: AVCapturePhotoCaptureDelegate {
    public func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishProcessingPhoto photo: AVCapturePhoto,
        error: Error?
    ) {
        captureLock.lock()
        let continuation = activePhotoContinuation
        activePhotoContinuation = nil
        captureLock.unlock()

        guard let continuation else { return }

        if let error {
            continuation.resume(throwing: StudioError.photoCaptureFailed(error.localizedDescription))
            return
        }

        guard let data = photo.fileDataRepresentation() else {
            continuation.resume(throwing: StudioError.invalidImageData)
            return
        }

        continuation.resume(returning: data)
    }
}
