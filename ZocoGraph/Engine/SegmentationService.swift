import Foundation
import CoreImage
import CoreImage.CIFilterBuiltins
import Vision

/// Métricas geométricas de cada objeto conectado detectado por Vision, usadas para elegir
/// automáticamente el producto principal y descartar objetos secundarios en los bordes.
public struct ForegroundInstanceMetrics: Equatable, Sendable {
    public let instanceID: Int
    /// Fracción del área total de la imagen ocupada por este objeto `[0, 1]`.
    public let areaFraction: Double
    /// Centroide normalizado `[0, 1]` (origen en `(0.5, 0.5)` = centro del encuadre).
    public let centroidX: Double
    public let centroidY: Double
    /// `true` si algún píxel del objeto toca el margen exterior del encuadre (objetos cortados).
    public let touchesBorder: Bool

    public init(
        instanceID: Int,
        areaFraction: Double,
        centroidX: Double,
        centroidY: Double,
        touchesBorder: Bool
    ) {
        self.instanceID = instanceID
        self.areaFraction = areaFraction
        self.centroidX = centroidX
        self.centroidY = centroidY
        self.touchesBorder = touchesBorder
    }
}

/// Resultado de separar componentes espacialmente desconectados sobre el mapa ligero de Vision.
public struct ConnectedComponentsMap: Sendable {
    public let width: Int
    public let height: Int
    /// ID de componente (`0` = fondo, `1...N` = cada objeto espacialmente separado), fila 0 = borde superior.
    public let labels: [UInt16]
    /// Mapeo de cada componente `1...N` al ID de instancia original de Vision.
    public let componentToVisionID: [Int: Int]
    public let metrics: [ForegroundInstanceMetrics]

    public var allComponentIDs: IndexSet {
        IndexSet(metrics.map(\.instanceID))
    }
}

/// Contexto inmutable de objetos detectados (separados por componentes conectados) que permite:
/// 1. Aislar el producto principal incluso cuando Vision agrupa varios objetos desconectados bajo un mismo ID.
/// 2. Tocar sobre el lienzo para sumar o quitar accesorios secundarios (p. ej. la etiqueta de un saquito de té).
public final class InstanceSegmentationContext: @unchecked Sendable {
    public let allInstances: IndexSet
    public let primaryInstanceID: Int
    public let targetSize: CGSize

    private let observation: VNInstanceMaskObservation
    private let handler: VNImageRequestHandler
    private let components: ConnectedComponentsMap

    init(
        observation: VNInstanceMaskObservation,
        handler: VNImageRequestHandler,
        components: ConnectedComponentsMap,
        primaryInstanceID: Int,
        targetSize: CGSize
    ) {
        self.observation = observation
        self.handler = handler
        self.components = components
        self.allInstances = components.allComponentIDs
        self.primaryInstanceID = primaryInstanceID
        self.targetSize = targetSize
    }

    /// Genera la máscara a resolución completa para los componentes seleccionados.
    ///
    /// Si el componente seleccionado comparte su ID de Vision con otros objetos descartados
    /// (por ejemplo, un vaso o plato cortado en el borde), aplica una compuerta espacial
    /// ligeramente dilatada sobre la máscara Full-Res de Vision para preservar bordes de alta
    /// resolución y eliminar el 100% de los objetos ajenos.
    public func generateAlignedMask(for selectedComponents: IndexSet) throws -> CIImage {
        let validComponents = selectedComponents.intersection(allInstances)
        guard !validComponents.isEmpty else {
            throw StudioError.noSubjectDetected
        }

        var visionIDs = IndexSet()
        for compID in validComponents {
            if let vID = components.componentToVisionID[compID] {
                visionIDs.insert(vID)
            }
        }
        guard !visionIDs.isEmpty else {
            throw StudioError.noSubjectDetected
        }

        let maskPixelBuffer: CVPixelBuffer
        do {
            maskPixelBuffer = try observation.generateScaledMaskForImage(
                forInstances: visionIDs,
                from: handler
            )
        } catch {
            throw StudioError.segmentationFailed(error.localizedDescription)
        }

        let highResVisionMask = Self.alignMaskPixelBuffer(maskPixelBuffer, to: targetSize)

        // Comprobamos si algún otro componente NO seleccionado comparte alguno de los `visionIDs`.
        let needsSpatialGate = components.componentToVisionID.contains { compID, vID in
            visionIDs.contains(vID) && !validComponents.contains(compID)
        }

        guard needsSpatialGate,
              let gateImage = makeComponentGateMask(for: validComponents) else {
            return highResVisionMask
        }

        // Multiplicación segura con alfa = 1.0 en ambas entradas para eliminar objetos desconectados
        // sin afectar el borde de alta resolución del producto principal.
        let targetRect = CGRect(origin: .zero, size: targetSize)
        let opaqueHighRes = highResVisionMask
            .composited(over: CIImage(color: .black))
            .cropped(to: targetRect)
        let opaqueGate = gateImage
            .composited(over: CIImage(color: .black))
            .cropped(to: targetRect)

        let multiply = CIFilter.multiplyCompositing()
        multiply.inputImage = opaqueHighRes
        multiply.backgroundImage = opaqueGate
        return (multiply.outputImage ?? opaqueHighRes).cropped(to: targetRect)
    }

    /// Devuelve el ID de componente bajo una coordenada normalizada en el espacio **CoreImage**
    /// (`normX ∈ [0, 1]` izquierda→derecha, `normCIY ∈ [0, 1]` abajo→arriba).
    ///
    /// Conversión de coordenadas CoreImage → mapa de componentes (origen superior-izquierdo):
    /// - Fila `0` = borde SUPERIOR; en CoreImage `normCIY = 1` es el borde SUPERIOR.
    /// - Por ello: `row = Int((1.0 - normCIY) * (height - 1))`.
    public func instanceID(atNormalizedCoreImagePoint point: CGPoint) -> Int? {
        guard point.x >= 0.0, point.x <= 1.0, point.y >= 0.0, point.y <= 1.0 else {
            return nil
        }
        let width = components.width
        let height = components.height
        guard width > 0, height > 0 else { return nil }

        let centerCol = min(max(Int(round(Double(point.x) * Double(width - 1))), 0), width - 1)
        let centerRow = min(max(Int(round((1.0 - Double(point.y)) * Double(height - 1))), 0), height - 1)

        let directID = Int(components.labels[centerRow * width + centerCol])
        if directID > 0 && allInstances.contains(directID) {
            return directID
        }

        // Búsqueda tolerante (~2.5% del lado menor) para accesorios pequeños como etiquetas.
        let searchRadius = max(4, min(width, height) / 38)
        var bestID: Int?
        var bestDistSq = Int.max

        let minRow = max(0, centerRow - searchRadius)
        let maxRow = min(height - 1, centerRow + searchRadius)
        let minCol = max(0, centerCol - searchRadius)
        let maxCol = min(width - 1, centerCol + searchRadius)

        for row in minRow...maxRow {
            let dy = row - centerRow
            let rowOffset = row * width
            for col in minCol...maxCol {
                let candidate = Int(components.labels[rowOffset + col])
                guard candidate > 0, allInstances.contains(candidate) else { continue }
                let dx = col - centerCol
                let distSq = dx * dx + dy * dy
                if distSq < bestDistSq {
                    bestDistSq = distSq
                    bestID = candidate
                }
            }
        }

        return bestID
    }

    /// Genera una máscara binaria ligeramente dilatada de los componentes elegidos
    /// para filtrar objetos desconectados preservando intacto el contorno Full-Res de Vision.
    private func makeComponentGateMask(for selectedComponents: IndexSet) -> CIImage? {
        let width = components.width
        let height = components.height
        guard width > 0, height > 0 else { return nil }

        var pixelBuffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_OneComponent8,
            nil,
            &pixelBuffer
        )
        guard status == kCVReturnSuccess, let buffer = pixelBuffer else {
            return nil
        }

        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }

        guard let baseAddress = CVPixelBufferGetBaseAddress(buffer) else {
            return nil
        }

        let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
        let dst = baseAddress.assumingMemoryBound(to: UInt8.self)

        for row in 0..<height {
            let srcOffset = row * width
            let dstRow = dst.advanced(by: row * bytesPerRow)
            for col in 0..<width {
                let label = Int(components.labels[srcOffset + col])
                dstRow[col] = (label > 0 && selectedComponents.contains(label)) ? 255 : 0
            }
        }

        let rawGate = CIImage(cvPixelBuffer: buffer)
        let gateExtent = rawGate.extent

        // Dilatamos ~3 px en el espacio de baja resolución + leve suavizado para no recortar
        // jamás el anti-aliasing de Vision sobre el objeto seleccionado.
        let dilate = CIFilter.morphologyMaximum()
        dilate.inputImage = rawGate
            .composited(over: CIImage(color: .black))
            .cropped(to: gateExtent)
        dilate.radius = 3.0
        let dilatedGate = (dilate.outputImage ?? rawGate).cropped(to: gateExtent)

        let scaleX = targetSize.width / max(gateExtent.width, 1.0)
        let scaleY = targetSize.height / max(gateExtent.height, 1.0)
        let scaled = dilatedGate
            .transformed(by: CGAffineTransform(translationX: -gateExtent.origin.x, y: -gateExtent.origin.y))
            .transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))

        return scaled.cropped(to: CGRect(origin: .zero, size: targetSize))
    }

    static func alignMaskPixelBuffer(_ maskPixelBuffer: CVPixelBuffer, to targetSize: CGSize) -> CIImage {
        // Zero-Copy: envolvemos directamente el CVPixelBuffer de Vision como CIImage.
        var maskImage = CIImage(cvPixelBuffer: maskPixelBuffer)

        if maskImage.extent.size != targetSize,
           maskImage.extent.width > 0,
           maskImage.extent.height > 0 {
            let scaleX = targetSize.width / maskImage.extent.width
            let scaleY = targetSize.height / maskImage.extent.height
            maskImage = maskImage.transformed(
                by: CGAffineTransform(scaleX: scaleX, y: scaleY)
            )
        }

        return maskImage.transformed(
            by: CGAffineTransform(
                translationX: -maskImage.extent.origin.x,
                y: -maskImage.extent.origin.y
            )
        )
    }
}

/// Resultado de la Etapa 2 (Segmentación) con la máscara del producto principal
/// y contexto opcional para alternar instancias secundarias por toque.
public struct SegmentationOutput: @unchecked Sendable {
    public let subjectImage: CIImage
    public let rawMask: CIImage
    public let pixelSize: CGSize
    public let selectedInstances: IndexSet
    public let instanceContext: InstanceSegmentationContext?

    public init(
        subjectImage: CIImage,
        rawMask: CIImage,
        pixelSize: CGSize,
        selectedInstances: IndexSet = IndexSet(integer: 1),
        instanceContext: InstanceSegmentationContext? = nil
    ) {
        self.subjectImage = subjectImage
        self.rawMask = rawMask
        self.pixelSize = pixelSize
        self.selectedInstances = selectedInstances
        self.instanceContext = instanceContext
    }
}

/// Etapa 2 del Pipeline: Segmentación On-Device con Apple Vision (ANE).
///
/// Actor dedicado aislado del hilo principal que ejecuta `VNGenerateForegroundInstanceMaskRequest`,
/// separa espacialmente todos los objetos desconectados (incluso si Vision los agrupa bajo un mismo ID),
/// selecciona únicamente el producto principal centrado y expone toque para alternar accesorios.
public actor SegmentationService {

    public init() {}

    /// Ejecuta la segmentación de primer plano 100% on-device sobre la imagen normalizada.
    public func segmentProduct(
        from normalizedInput: OrientationNormalizer.NormalizedInput
    ) throws -> SegmentationOutput {
        let request = VNGenerateForegroundInstanceMaskRequest()

        // Etapa 1 ya aplicó la orientación EXIF y trasladó el origen a (0, 0).
        let handler = VNImageRequestHandler(
            ciImage: normalizedInput.image,
            orientation: .up,
            options: [:]
        )

        do {
            try handler.perform([request])
        } catch {
            throw StudioError.segmentationFailed(error.localizedDescription)
        }

        guard let observation = request.results?.first else {
            throw StudioError.noSubjectDetected
        }

        let allVisionInstances = observation.allInstances
        guard !allVisionInstances.isEmpty else {
            throw StudioError.noSubjectDetected
        }

        // Separamos componentes conectados sobre el mapa ligero `observation.instanceMask`
        // para eliminar platos/vasos en los bordes aunque Vision los agrupe en el mismo ID.
        let components = Self.extractConnectedComponents(
            from: observation.instanceMask,
            validVisionInstances: allVisionInstances
        )

        guard let primaryID = Self.selectPrimaryInstance(from: components.metrics) else {
            throw StudioError.noSubjectDetected
        }

        let initialSelection = IndexSet(integer: primaryID)
        let context = InstanceSegmentationContext(
            observation: observation,
            handler: handler,
            components: components,
            primaryInstanceID: primaryID,
            targetSize: normalizedInput.pixelSize
        )

        let alignedMask = try context.generateAlignedMask(for: initialSelection)

        return SegmentationOutput(
            subjectImage: normalizedInput.image,
            rawMask: alignedMask,
            pixelSize: normalizedInput.pixelSize,
            selectedInstances: initialSelection,
            instanceContext: context
        )
    }

    /// Selecciona el ID del objeto principal:
    /// - Prefiere objetos que NO tocan los bordes exteriores (descarta vasos/platos cortados).
    /// - Pondera cercanía al centro `(0.5, 0.5)` y tamaño relevante (evita elegir motas diminutas).
    public static func selectPrimaryInstance(
        from metrics: [ForegroundInstanceMetrics]
    ) -> Int? {
        guard !metrics.isEmpty else { return nil }
        if metrics.count == 1 {
            return metrics[0].instanceID
        }

        let minMeaningfulArea = 0.004
        let meaningful = metrics.filter { $0.areaFraction >= minMeaningfulArea }
        let candidates = meaningful.isEmpty ? metrics : meaningful

        let scored = candidates.map { item -> (id: Int, score: Double) in
            let distFromCenter = hypot(item.centroidX - 0.5, item.centroidY - 0.5)
            let centerWeight = max(0.05, 1.0 - distFromCenter * 1.45)
            let areaWeight = sqrt(max(item.areaFraction, 0.0001))
            // Penalización fuerte a objetos cortados contra el borde del encuadre.
            let borderWeight = item.touchesBorder ? 0.18 : 1.0
            let score = centerWeight * areaWeight * borderWeight
            return (item.instanceID, score)
        }

        return scored.max(by: { $0.score < $1.score })?.id
    }

    /// Extrae componentes 4-conectados desde el `CVPixelBuffer` ligero `observation.instanceMask`.
    private static func extractConnectedComponents(
        from instanceMask: CVPixelBuffer,
        validVisionInstances: IndexSet
    ) -> ConnectedComponentsMap {
        CVPixelBufferLockBaseAddress(instanceMask, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(instanceMask, .readOnly) }

        let width = CVPixelBufferGetWidth(instanceMask)
        let height = CVPixelBufferGetHeight(instanceMask)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(instanceMask)

        guard width > 0, height > 0,
              let baseAddress = CVPixelBufferGetBaseAddress(instanceMask) else {
            return ConnectedComponentsMap(
                width: 0,
                height: 0,
                labels: [],
                componentToVisionID: [:],
                metrics: []
            )
        }

        let bytes = baseAddress.assumingMemoryBound(to: UInt8.self)
        return labelConnectedComponents(
            maskBytes: bytes,
            width: width,
            height: height,
            bytesPerRow: bytesPerRow,
            validVisionInstances: validVisionInstances
        )
    }

    /// Etiquetado determinista de componentes 4-conectados sobre un buffer de IDs de instancia.
    /// Dos píxeles vecinos pertenecen al mismo componente solo si comparten el mismo ID de Vision (> 0).
    public static func labelConnectedComponents(
        maskBytes: UnsafePointer<UInt8>,
        width: Int,
        height: Int,
        bytesPerRow: Int,
        validVisionInstances: IndexSet
    ) -> ConnectedComponentsMap {
        let count = width * height
        guard count > 0 else {
            return ConnectedComponentsMap(
                width: 0,
                height: 0,
                labels: [],
                componentToVisionID: [:],
                metrics: []
            )
        }

        var labels = [UInt16](repeating: 0, count: count)
        var componentToVisionID: [Int: Int] = [:]
        var metrics: [ForegroundInstanceMetrics] = []

        // Margen del ~3.5% en los bordes exteriores para detectar vasos/platos cortados en la mesa.
        let borderMargin = max(3, min(width, height) / 28)
        let totalPixels = Double(count)

        var queue = [Int]()
        queue.reserveCapacity(1024)
        var nextLabel: UInt16 = 0

        for startRow in 0..<height {
            let rowPtr = maskBytes.advanced(by: startRow * bytesPerRow)
            for startCol in 0..<width {
                let startIdx = startRow * width + startCol
                if labels[startIdx] != 0 { continue }

                let visionID = Int(rowPtr[startCol])
                guard visionID > 0, validVisionInstances.contains(visionID) else { continue }
                guard nextLabel < UInt16.max - 1 else { break }

                nextLabel &+= 1
                let currentLabel = nextLabel

                labels[startIdx] = currentLabel
                queue.removeAll(keepingCapacity: true)
                queue.append(startIdx)

                var head = 0
                var pixelCount = 0
                var sumX = 0.0
                var sumY = 0.0
                var touchesBorder = false

                while head < queue.count {
                    let idx = queue[head]
                    head += 1

                    let r = idx / width
                    let c = idx - r * width

                    pixelCount += 1
                    sumX += Double(c)
                    sumY += Double(r)

                    if r < borderMargin || r >= height - borderMargin ||
                       c < borderMargin || c >= width - borderMargin {
                        touchesBorder = true
                    }

                    // 4 vecinos (arriba, abajo, izquierda, derecha)
                    if r > 0 {
                        let nIdx = idx - width
                        if labels[nIdx] == 0 && Int(maskBytes[(r - 1) * bytesPerRow + c]) == visionID {
                            labels[nIdx] = currentLabel
                            queue.append(nIdx)
                        }
                    }
                    if r + 1 < height {
                        let nIdx = idx + width
                        if labels[nIdx] == 0 && Int(maskBytes[(r + 1) * bytesPerRow + c]) == visionID {
                            labels[nIdx] = currentLabel
                            queue.append(nIdx)
                        }
                    }
                    if c > 0 {
                        let nIdx = idx - 1
                        if labels[nIdx] == 0 && Int(maskBytes[r * bytesPerRow + (c - 1)]) == visionID {
                            labels[nIdx] = currentLabel
                            queue.append(nIdx)
                        }
                    }
                    if c + 1 < width {
                        let nIdx = idx + 1
                        if labels[nIdx] == 0 && Int(maskBytes[r * bytesPerRow + (c + 1)]) == visionID {
                            labels[nIdx] = currentLabel
                            queue.append(nIdx)
                        }
                    }
                }

                let areaFraction = Double(pixelCount) / totalPixels
                // Descartamos ruido aislado diminuto (< 0.10% del encuadre) para no ensuciar la lista.
                if areaFraction >= 0.001 || metrics.isEmpty {
                    let compID = Int(currentLabel)
                    componentToVisionID[compID] = visionID
                    metrics.append(
                        ForegroundInstanceMetrics(
                            instanceID: compID,
                            areaFraction: areaFraction,
                            centroidX: (sumX / Double(pixelCount)) / Double(width),
                            centroidY: 1.0 - ((sumY / Double(pixelCount)) / Double(height)),
                            touchesBorder: touchesBorder
                        )
                    )
                }
            }
        }

        return ConnectedComponentsMap(
            width: width,
            height: height,
            labels: labels,
            componentToVisionID: componentToVisionID,
            metrics: metrics
        )
    }
}
