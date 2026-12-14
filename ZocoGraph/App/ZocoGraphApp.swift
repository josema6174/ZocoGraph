import SwiftUI

/// Contenedor raíz de navegación entre Pantalla de Inicio (Demo), Captura y Estudio Interactivo.
private struct RootStudioContainerView: View {
    @State private var captureViewModel = CaptureViewModel()
    @State private var studioViewModel: StudioViewModel?
    @State private var hasDismissedWelcome = false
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
                        .foregroundStyle(StudioTheme.textPrimary)
                    Text(initializationError.localizedDescription)
                        .font(.subheadline)
                        .foregroundStyle(StudioTheme.textSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 28)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(StudioTheme.background.ignoresSafeArea())
            } else if !hasDismissedWelcome {
                WelcomeDemoView {
                    withAnimation(.easeInOut(duration: 0.28)) {
                        hasDismissedWelcome = true
                    }
                }
                .transition(.opacity)
            } else if isEditing, let studioViewModel {
                StudioEditorView(viewModel: studioViewModel) {
                    withAnimation(.easeInOut(duration: 0.22)) {
                        isEditing = false
                    }
                }
                .transition(.opacity)
            } else {
                CameraCaptureView(viewModel: captureViewModel) { imageData in
                    guard let studioViewModel else { return }
                    withAnimation(.easeInOut(duration: 0.22)) {
                        isEditing = true
                    }
                    Task {
                        await studioViewModel.loadProductImage(data: imageData)
                    }
                }
                .transition(.opacity)
            }
        }
        .preferredColorScheme(.dark)
        .tint(StudioTheme.accent)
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
