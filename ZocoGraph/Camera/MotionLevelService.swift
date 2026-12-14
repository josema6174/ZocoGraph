import Foundation
import CoreMotion

/// Lectura de nivelación del dispositivo para el asistente de horizonte/inclinación de cámara.
public struct DeviceLevelReading: Equatable, Sendable {
    /// Ángulo de inclinación lateral (roll) en grados; `0°` = perfectamente nivelado.
    public let rollDegrees: Double
    /// Ángulo de cabeceo (pitch) en grados; útil para tomas cenitales (`~0°` mirando abajo).
    public let pitchDegrees: Double
    /// `true` cuando el horizonte está nivelado dentro de ±1.5°.
    public let isHorizonLevel: Bool
    /// `true` cuando el teléfono apunta perpendicularmente hacia abajo (modo flat-lay).
    public let isFlatLayLevel: Bool

    public static let neutral = DeviceLevelReading(
        rollDegrees: 0,
        pitchDegrees: 0,
        isHorizonLevel: true,
        isFlatLayLevel: false
    )
}

/// Servicio ligero de CoreMotion para alimentar el nivelador de la cámara en tiempo real.
public final class MotionLevelService: @unchecked Sendable {
    private let motionManager = CMMotionManager()
    private let queue: OperationQueue = {
        let q = OperationQueue()
        q.name = "com.zocograph.motion.level"
        q.maxConcurrentOperationCount = 1
        return q
    }()

    public init() {}

    public var isAvailable: Bool {
        motionManager.isDeviceMotionAvailable
    }

    public func startUpdates(onReading: @escaping @Sendable (DeviceLevelReading) -> Void) {
        guard motionManager.isDeviceMotionAvailable else {
            onReading(.neutral)
            return
        }
        motionManager.deviceMotionUpdateInterval = 1.0 / 30.0
        motionManager.startDeviceMotionUpdates(to: queue) { motion, _ in
            guard let gravity = motion?.gravity else { return }

            // Calculamos la inclinación del horizonte respecto a la gravedad en orientación vertical.
            let rollRad = atan2(gravity.x, -gravity.y)
            let rollDeg = rollRad * 180.0 / .pi

            // Ángulo de cabeceo (0° = plano mirando hacia abajo/arriba, 90° = vertical).
            let pitchRad = asin(min(max(-gravity.z, -1.0), 1.0))
            let pitchDeg = pitchRad * 180.0 / .pi

            let isHorizonLevel = abs(rollDeg) <= 1.5
            let isFlatLay = abs(gravity.z + 1.0) <= 0.04 && abs(gravity.x) <= 0.04 && abs(gravity.y) <= 0.04

            onReading(
                DeviceLevelReading(
                    rollDegrees: rollDeg,
                    pitchDegrees: pitchDeg,
                    isHorizonLevel: isHorizonLevel,
                    isFlatLayLevel: isFlatLay
                )
            )
        }
    }

    public func stopUpdates() {
        if motionManager.isDeviceMotionActive {
            motionManager.stopDeviceMotionUpdates()
        }
    }
}
