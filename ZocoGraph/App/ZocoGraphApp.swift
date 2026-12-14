import SwiftUI

/// Contenedor raíz de navegación entre Captura y Estudio Interactivo.
private struct RootStudioContainerView: View {
    @State private var captureViewModel = CaptureViewModel()
    @State private var studioViewModel: StudioViewModel?
    @State private var isEditing = false
    @State private var initializationError: StudioError?

    var body: some View {
        Group {
            if let initializationError {
                VStack(spacing: 16) {
                    Image(systemName: "exclamationmark.octagon.fill")
                        .font(.system(size: 48))
                        .foregroundStyle(.red)
                    Text("No se pudo iniciar ZocoGraph")
                        .font(.headline)
                    Text(initializationError.localizedDescription)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 28)
                }
            } else if isEditing, let studioViewModel {
                StudioEditorView(viewModel: studioViewModel) {
                    isEditing = false
                }
            } else {
                CameraCaptureView(viewModel: captureViewModel) { imageData in
                    guard let studioViewModel else { return }
                    isEditing = true
                    Task {
                        await studioViewModel.loadProductImage(data: imageData)
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
        .task {
            if studioViewModel == nil && initializationError == nil {
                do {
                    let provider = try MetalContextProvider.makeShared()
                    let engine = StudioRenderEngine(metalProvider: provider)
                    studioViewModel = StudioViewModel(renderEngine: engine)
                } catch let error as StudioError {
                    initializationError = error
                } catch {
                    initializationError = .metalDeviceUnavailable
                }
            }
        }
    }
}

@main
struct ZocoGraphApp: App {
    var body: some Scene {
        WindowGroup {
            RootStudioContainerView()
        }
    }
}
