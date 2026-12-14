# ZocoGraph

**Estudio fotográfico de producto para iOS, 100% On-Device.**

ZocoGraph es una aplicación nativa de iOS diseñada para comerciantes, emprendedores y creadores de contenido de e-commerce (inspirada en *Square Photo Studio*). Permite fotografiar un producto o importarlo desde la fototeca, eliminar automáticamente el fondo mediante el **Apple Neural Engine** y componer imágenes profesionales de estudio con fondos, sombras realistas, armonización de luz (*Light Wrap*) y exportación a resolución completa — **sin conexión a internet y completamente funcional en modo avión**.

---

## Características Principales

- **100% On-Device y Offline:** Cero APIs en la nube, cero servidores remotos y cero librerías externas de procesamiento de imagen. Todo se ejecuta localmente sobre los frameworks nativos de Apple.
- **Captura Asistida (`AVFoundation` + `CoreMotion`):** Cámara nativa con retícula de tercios, nivelador de horizonte/inclinación en tiempo real, control de flash, enfoque táctil e importación directa desde la fototeca (`PhotosPicker`).
- **Segmentación Automática (`Vision`):** Detección y recorte del producto principal en milisegundos mediante `VNGenerateForegroundInstanceMaskRequest`.
- **Estudio Interactivo a 60 FPS (`CoreImage` + `Metal`):**
  - **Fondos de estudio:** Colores sólidos (blanco puro `#FFFFFF`, neutros, pasteles y selector libre), degradados suaves, superficies procedurales en GPU (mármol, madera y concreto) y opción sin fondo (transparente).
  - **Sombras realistas:**
    - *Sombra de contacto (Contact Shadow):* Compresión vertical corta y densa anclada a la base del producto.
    - *Sombra proyectada (Cast Shadow):* Sombra direccional con ángulo de luz (`0°–360°`), distancia, suavidad y opacidad.
  - **Armonización de luz y color:** Exposición, contraste y temperatura aplicados **exclusivamente al producto** (sin alterar el fondo), más un shader personalizado de **Light Wrap** en Metal (`1%–3%` del color dominante del fondo en el perímetro del objeto) y control fino de erosión de bordes (`1–2 px`).
  - **Encuadre y formatos:** Presets `1:1`, `4:5`, `9:16` y `16:9`, control de escala, margen y arrastre directo sobre el lienzo.
- **Exportación Full-Res:** Renderizado a resolución nativa completa en **PNG** (con opción de fondo transparente) o **JPEG** de alta calidad, con guardado directo en Fototeca (`Photos`) y compartición nativa (`ShareLink`).

---

## Stack Tecnológico

| Área | Tecnología Nativa |
| :--- | :--- |
| **Plataforma** | iOS 17.0+ |
| **Lenguaje y Concurrencia** | Swift 6 (`complete` strict concurrency), `async/await`, `actor` |
| **Interfaz** | SwiftUI + Observation (`@Observable`, `@MainActor`) |
| **Captura e Importación** | `AVFoundation`, `CoreMotion`, `PhotosUI` (`PhotosPicker`), `Photos` |
| **Segmentación IA** | `Vision` (`VNGenerateForegroundInstanceMaskRequest` en ANE) |
| **Motor Gráfico y Shaders** | `CoreImage` (`CIContext(mtlDevice:)`) + `Metal` (`MTKView`, `.ci.metal`) |
| **Dependencias Externas** | Ninguna (`0` paquetes de terceros) |

---

## Arquitectura

El proyecto separa estrictamente responsabilidades en tres capas (ver reglas permanentes en [AGENTS.md](./AGENTS.md)):

```text
Presentation (Views)        → SwiftUI declarativo puro + MTKView (sin lógica de imagen ni buffers)
        │
        ▼
State (ViewModels)          → Clases @Observable aisladas en @MainActor (estado reactivo y errores)
        │
        ▼
Engine (Actors / GPU)       → Actores aislados (SegmentationService, StudioRenderEngine) + único CIContext Metal
```

### Decisiones Clave de Rendimiento y Memoria

1. **Zero-Copy en GPU:** Durante la edición interactiva nunca se convierte la imagen a `UIImage` ni se copian buffers Full-Res a CPU. Todo el grafo vive en GPU como `CIImage` / `CVPixelBuffer` / `MTLTexture`, reutilizando una única instancia compartida de `CIContext` respaldada por `MTLDevice` (`MetalContextProvider`). `MetalPreviewView` dibuja la `CIImage` directamente sobre el `MTLTexture` del `MTKView`.
2. **Doble Resolución con Grafo Único:**
   - **Modo Edición (Preview):** Al cargar la imagen, se cachea en textura GPU una versión acotada a un máximo de **`1080px`** en su lado mayor para mantener **60 FPS fluidos** al mover sliders.
   - **Modo Exportación (Full-Res):** Se ejecuta **exactamente el mismo método `buildCompositionGraph(...)`** sobre la imagen y máscara originales a resolución completa, escalando los radios y distancias de forma proporcional a la resolución para garantizar fidelidad visual 1:1.
3. **Sistemas de Coordenadas Documentados:** Todas las conversiones entre el espacio de `CoreImage` (origen **inferior-izquierdo**, eje Y ascendente) y `SwiftUI`/`UIKit` (origen **superior-izquierdo**, eje Y descendente) están explícitamente documentadas en el código (gradiente de fondo, base de sombras en `minY`, ángulo de sombra proyectada y desplazamiento por gestos).
4. **Calidad y Seguridad:** Cero *force unwraps* (`!`, `try!`, `as!`) en código de producción. Todos los fallos de cámara, permisos, segmentación, Metal o exportación se modelan con `StudioError` (`LocalizedError`) y estados recuperables en UI.

---

## Cómo Funciona el Pipeline de Imagen (4 Etapas)

```text
Imagen cruda (AVFoundation / PhotosPicker)
  │
  ├─► Etapa 1: OrientationNormalizer
  │     Lee metadato EXIF (CGImagePropertyOrientation), aplica la orientación
  │     y normaliza el origen a (0, 0) antes de invocar Vision.
  │
  ├─► Etapa 2: SegmentationService (actor)
  │     Ejecuta VNGenerateForegroundInstanceMaskRequest en el Neural Engine
  │     y envuelve la máscara CVPixelBuffer directamente como CIImage (Zero-Copy).
  │
  ├─► Etapa 3: MaskRefinementFilter (Alpha Matting)
  │     Aplica erosión morfológica mínima (CIMorphologyMinimum, 1–2 px)
  │     y suavizado guiado (CIGuidedFilter) usando la imagen RGB como guía.
  │
  └─► Etapa 4: StudioRenderEngine (actor) + GPU Composition
        Orden de capas:
        1. Fondo (BackgroundGenerator: sólido, degradado, textura o transparente)
        2. Sombra proyectada (ShadowComposer: cizalladura afín + blur amplio, 15%–30%)
        3. Sombra de contacto (ShadowComposer: compresión Y 15%–25% en base + blur corto, 60%–80%)
        4. Producto (exposición/contraste/temperatura exclusivos + shader Metal LightWrap 1%–3%)
```

---

## Estructura del Proyecto

```text
ZocoGraph/
├── AGENTS.md                        # Reglas permanentes de arquitectura y desarrollo
├── README.md                        # Documentación general del proyecto
├── .gitignore                       # Exclusiones para macOS, Xcode y Swift
├── ZocoGraph.xcodeproj/             # Proyecto Xcode (targets App y Tests)
├── ZocoGraph/
│   ├── App/
│   │   └── ZocoGraphApp.swift       # Punto de entrada e inicialización del motor Metal
│   ├── Models/                      # Parámetros Sendable, presets y StudioError
│   ├── Engine/
│   │   ├── MetalContextProvider.swift   # Única instancia compartida de MTLDevice y CIContext
│   │   ├── OrientationNormalizer.swift  # Etapa 1: Normalización EXIF
│   │   ├── SegmentationService.swift    # Etapa 2: Actor Vision on-device
│   │   ├── MaskRefinementFilter.swift   # Etapa 3: Erosión morfológica + CIGuidedFilter
│   │   ├── BackgroundGenerator.swift    # Etapa 4: Fondos sólidos, degradados y texturas GPU
│   │   ├── ShadowComposer.swift         # Etapa 4: Contact Shadow y Cast Shadow
│   │   ├── StudioRenderEngine.swift     # Actor coordinador del grafo Preview / Full-Res
│   │   └── Shaders/
│   │       └── LightWrap.ci.metal       # Shader CoreImage Metal de sangrado perimetral (1%–3%)
│   ├── Camera/                      # CameraService (AVFoundation), MotionLevelService y PhotoLibraryService
│   ├── ViewModels/                  # CaptureViewModel y StudioViewModel (@Observable @MainActor)
│   ├── Views/
│   │   ├── Capture/                 # CameraCaptureView y GridLevelOverlay
│   │   ├── Studio/                  # StudioEditorView, MetalPreviewView y Controls/
│   │   └── Export/                  # ExportSheetView
│   └── Resources/                   # Info.plist y Assets.xcassets
└── ZocoGraphTests/
    ├── PipelineTests/               # Tests de EXIF, coordenadas, GPU bake y doble resolución
    └── ViewModelTests/              # Tests de estado, clamping y errores recuperables
```

---

## Requisitos y Ejecución

### Requisitos
- **macOS** con **Xcode 15+** (probado en Xcode 26 con Swift 6)
- **Dispositivo iOS 17.0+** (recomendado para cámara física y Neural Engine) o **Simulador iOS** (permite importar imágenes desde Fototeca y ejecutar tests)
- *(Opcional en Xcode 26+)* Descargar el componente de compilación Metal para compilar `LightWrap.ci.metal` a `.metallib`:
  ```bash
  xcodebuild -downloadComponent MetalToolchain
  ```
  *(Si no está instalado, el proyecto compila normalmente y aplica un fallback GPU equivalente en CoreImage).*

### Abrir y ejecutar en Xcode
1. Abre `ZocoGraph.xcodeproj` en Xcode.
2. Selecciona el esquema `ZocoGraph` y un destino iOS 17.0+ (simulador o iPhone conectado).
3. Pulsa **Run (`⌘R`)**.

### Compilar y ejecutar tests desde terminal
```bash
xcodebuild \
  -project ZocoGraph.xcodeproj \
  -scheme ZocoGraph \
  -destination "platform=iOS Simulator,name=iPhone 17 Pro" \
  test CODE_SIGNING_ALLOWED=NO
```
