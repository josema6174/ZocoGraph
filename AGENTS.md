---
description: Reglas permanentes de arquitectura, stack tecnológico, pipeline de imagen y calidad de código para ZocoGraph (Estudio Fotográfico de Producto iOS 100% On-Device).
---

# Reglas de Desarrollo y Arquitectura — ZocoGraph (Estudio Fotográfico de Producto iOS On-Device)

Estas reglas son **permanentes y obligatorias** para todas las sesiones futuras de desarrollo en este repositorio. Ningún cambio debe violar estas restricciones.

---

## 1. Propósito de la Aplicación y Restricción Fundamental

**Qué es:** ZocoGraph es una aplicación nativa de iOS para fotografía y edición de productos de e-commerce (inspirada en Square Photo Studio). Permite a comerciantes, emprendedores y creadores tomar una foto de un producto o importarla desde su fototeca, eliminar el fondo automáticamente y componer una imagen con iluminación, sombras y fondos de estudio profesionales.

**Restricción Fundamental (100% On-Device / Offline):**
- Todo el procesamiento de visión artificial, segmentación, recorte, sombras, armonización de luz y renderizado debe ejecutarse **100% localmente en el dispositivo (on-device)**.
- Está **estrictamente prohibido** utilizar APIs de IA en la nube, servidores externos de inferencia, endpoints remotos o SDKs que requieran conexión a internet.
- La aplicación debe funcionar completamente en **modo avión**.

---

## 2. Stack Tecnológico Obligatorio

- **Plataforma y Target:** iOS 17.0+ (nativo).
- **Lenguaje y UI:** Swift 5.10+ / Swift 6 con SwiftUI y Observation (`@Observable`).
- **Concurrencia:** Swift Concurrency (`async/await` y `actor` dedicados para aislar el motor gráfico y de visión del hilo principal).
- **Captura e Importación:** `AVFoundation` (cámara nativa personalizada con retícula y nivelador) y `PhotosUI` (`PhotosPicker`).
- **Segmentación On-Device:** Framework nativo **Apple Vision** (`VNGenerateForegroundInstanceMaskRequest`) ejecutándose sobre el Apple Neural Engine (ANE). **Prohibido** empaquetar modelos `.onnx`, `.tflite` u otros modelos pesados de terceros.
- **Motor Gráfico y Shaders:** **CoreImage** (`CIContext` respaldado por `MTLDevice` para ejecución en GPU) y **Metal** (shaders `.metal` personalizados cuando un efecto exceda los filtros estándar de CoreImage, como el *Light Wrap*).
- **Dependencias:** **Cero librerías externas** de procesamiento de imagen. Utilizar exclusivamente frameworks nativos de Apple.

---

## 3. Flujo Funcional de la Aplicación

1. **Captura o Selección:**
   - Cámara nativa integrada (`AVFoundation`) asistida por retícula de encuadre y nivelador de horizonte/inclinación.
   - Importación de imágenes existentes desde la fototeca mediante `PhotosPicker`.
2. **Segmentación Automática:**
   - Al ingresar la imagen, el sistema detecta automáticamente el producto principal, genera su máscara alfa en milisegundos y aísla el objeto del fondo original.
3. **Estudio Interactivo (Vista Previa en Tiempo Real a 60 FPS):**
   - **Fondo:** Colores sólidos de estudio (blanco puro `#FFFFFF`, tonos neutros/pastel), degradados suaves o texturas de superficie (mármol, madera, concreto).
   - **Sombras Realistas:**
     - *Sombra de contacto (Contact Shadow):* Sombra corta y densa justo debajo de la base del producto para anclarlo visualmente a la superficie.
     - *Sombra proyectada (Cast Shadow):* Sombra direccional con controles de ángulo de luz, distancia, suavidad (blur) e intensidad.
   - **Armonización de Luz (*Light Wrap* y Color):**
     - Ajustes de exposición, contraste y temperatura aplicados **exclusivamente sobre el producto** (sin alterar el fondo).
     - Sangrado sutil del color dominante del fondo sobre los bordes externos del producto (*Light Wrap*) para integrar la iluminación con el entorno.
   - **Encuadre y Formato:**
     - Presets de relación de aspecto para e-commerce y redes sociales: `1:1`, `4:5`, `9:16` y `16:9`.
     - Controles interactivos de escala y márgenes del producto dentro del lienzo.
4. **Exportación Full-Res:**
   - Renderizado a resolución original completa en **PNG** (con opción de fondo transparente) o **JPEG** de alta calidad.
   - Guardado en la fototeca (`Photos`) o compartición nativa mediante `ShareLink`.

---

## 4. Arquitectura y Separación de Capas

Respetar estrictamente la separación de responsabilidades en tres capas:

1. **Presentation (`Views`):**
   - Vistas declarativas en SwiftUI.
   - **Prohibido** contener lógica de procesamiento de imagen, llamadas directas a Vision/CoreImage o manipulación de buffers (`CVPixelBuffer`, `CGImage`, `MTLTexture`).
2. **State (`ViewModels`):**
   - Clases `@Observable` aisladas en `@MainActor`.
   - Mantienen los parámetros de edición (ángulo de luz, opacidad/distancia/blur de sombras, tipo y color de fondo, ajustes de color del producto, escala, márgenes, preset de aspecto) y el estado de carga/error.
   - Coordinan y disparan actualizaciones reactivas hacia los actores del motor sin bloquear el hilo principal.
3. **Engine (`StudioRenderEngine` / `SegmentationService`):**
   - `actor` dedicados e independientes del hilo principal.
   - Encargados de ejecutar Vision, administrar el `CIContext` respaldado por Metal y construir/evaluar el grafo de `CIImage`.

---

## 5. Pipeline Técnico de Procesamiento de Imágenes (4 Etapas)

Todo procesamiento de imagen debe seguir exactamente estas cuatro etapas:

### Etapa 1 — Normalización de Orientación
- Leer siempre el metadato EXIF (`CGImagePropertyOrientation`) de la captura o imagen importada **antes** de invocar `VNImageRequestHandler`.
- Aplicar o propagar consistentemente la orientación para garantizar que la máscara generada y la imagen RGB compartan exactamente el mismo sistema de coordenadas y dimensiones orientadas.

### Etapa 2 — Segmentación (`Vision`)
- Ejecutar `VNGenerateForegroundInstanceMaskRequest` fuera del hilo principal (dentro del actor `SegmentationService`).
- Generar la máscara alfa de alta precisión correspondiente al producto principal.

### Etapa 3 — Refinamiento de Bordes (*Alpha Matting*)
- Aplicar erosión morfológica mínima (`CIMorphologyMinimum` con radio de `1` a `2 px`) sobre la máscara para recortar halos residuales del fondo original.
- Aplicar suavizado guiado / refinamiento de contorno sobre la máscara antes de componer el sujeto.

### Etapa 4 — Composición en GPU (`CoreImage` + `Metal`)
- **Ajustes de Color del Producto:** Aplicar exposición, contraste y temperatura únicamente a la capa del producto recortado.
- **Sombra de Contacto (*Contact Shadow*):** Comprimir verticalmente la zona inferior de la máscara (escala Y aproximada entre `15%` y `25%`), aplicar desenfoque gaussiano corto (`CIGaussianBlur`) y opacidad alta (`60%`–`80%`).
- **Sombra Proyectada (*Cast Shadow*):** Duplicar la máscara completa, aplicar transformación afín/perspectiva (`CIAffineTransform` / perspectiva) según el vector de luz definido por el usuario, tintar y aplicar desenfoque gaussiano amplio con opacidad baja (`15%`–`30%`).
- **Light Wrap:** Aplicar un shader de borde (`.metal` compilado para CoreImage/Metal) que mezcle entre `1%` y `3%` del color dominante del fondo exclusivamente en los píxeles perimetrales de la máscara del producto.
- **Orden de Composición:** Fondo → Sombra proyectada → Sombra de contacto → Producto (con ajustes de color + *Light Wrap*).

---

## 6. Reglas Estrictas de Implementación, Rendimiento y Calidad

### Gestión de Memoria (Zero-Copy)
- **Prohibido** convertir imágenes de alta resolución a `UIImage` o copiar buffers a CPU durante la edición interactiva.
- Mantener todo el grafo de composición en GPU como `CIImage` / `CVPixelBuffer` / `MTLTexture`.
- Reutilizar una **única instancia compartida de `CIContext`** inicializada con `MTLDevice` (`CIContext(mtlDevice:)`). Nunca instanciar `CIContext` por frame ni dentro de vistas.

### Doble Resolución (Preview vs. Export)
- **Modo Edición (Preview):** Ejecutar el grafo de `CIImage` sobre una versión reducida de la imagen y máscara (máximo **`1080px`** en su lado mayor) para garantizar **60 FPS fluidos** mientras el usuario manipula sliders y gestos.
- **Modo Exportación (Full-Res):** Ejecutar **exactamente el mismo grafo `CIImage`** (mismos parámetros y proporciones normalizadas) sobre la imagen original a resolución completa, sin degradar ni recortar innecesariamente la resolución nativa.

### Sistemas de Coordenadas
- Documentar explícitamente en comentarios del código **cualquier conversión** entre el espacio de coordenadas de `CoreImage` (origen **inferior-izquierdo**, eje Y ascendente) y `UIKit`/`SwiftUI` (origen **superior-izquierdo**, eje Y descendente).

### Calidad de Código y Manejo de Errores
- **Prohibido** usar *force unwraps* (`!`), `try!` o `as!` en código de producción.
- Manejar todos los errores de cámara, permisos (`AVCaptureDevice`, `PHPhotoLibrary`), segmentación Vision, compilación de shaders Metal y renderizado/exportación mediante tipos `Error` explícitos (`LocalizedError`) y estados recuperables claros en la UI.
- Cumplir con la concurrencia estricta de Swift 6 (`Sendable`, aislamiento de actores, sin *data races*).

---

## 7. Checklist de Verificación Antes de Dar por Terminada una Tarea

- [ ] ¿Todo el procesamiento funciona 100% offline y en modo avión sin dependencias externas?
- [ ] ¿Se usó únicamente `VNGenerateForegroundInstanceMaskRequest`, `CoreImage`, `Metal`, `AVFoundation` y `PhotosUI`?
- [ ] ¿Se respetó la separación `Views` (SwiftUI puro) / `ViewModels` (`@Observable` `@MainActor`) / `Engine` (`actor`)?
- [ ] ¿Se reutiliza un único `CIContext` sobre `MTLDevice` sin copias innecesarias a `UIImage`/CPU durante la edición?
- [ ] ¿El preview corre acotado a `1080px` y la exportación reutiliza el mismo grafo a resolución completa?
- [ ] ¿Están documentadas todas las conversiones de coordenadas CoreImage ↔ SwiftUI/UIKit?
- [ ] ¿Cero force unwraps (`!`) y errores modelados de forma recuperable?
