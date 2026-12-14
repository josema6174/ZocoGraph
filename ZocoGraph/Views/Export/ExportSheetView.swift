import SwiftUI

/// Hoja de exportación a resolución original completa (PNG con/sin transparencia o JPEG).
public struct ExportSheetView: View {
    @Bindable public var viewModel: StudioViewModel
    @Environment(\.dismiss) private var dismiss

    public init(viewModel: StudioViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section("Formato de Archivo") {
                    Picker("Formato", selection: $viewModel.exportConfiguration.format) {
                        ForEach(ExportFormat.allCases) { format in
                            Text(format.displayName).tag(format)
                        }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: viewModel.exportConfiguration.format) { _, newFormat in
                        if newFormat == .jpeg {
                            viewModel.exportConfiguration.transparentBackground = false
                        }
                        Task { await viewModel.generateFullResolutionExport() }
                    }

                    if viewModel.exportConfiguration.format == .png {
                        Toggle(
                            "Fondo Transparente (PNG Alfa)",
                            isOn: $viewModel.exportConfiguration.transparentBackground
                        )
                        .onChange(of: viewModel.exportConfiguration.transparentBackground) { _, _ in
                            Task { await viewModel.generateFullResolutionExport() }
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("Calidad JPEG")
                                Spacer()
                                Text("\(Int(viewModel.exportConfiguration.jpegQuality * 100))%")
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                            }
                            Slider(
                                value: $viewModel.exportConfiguration.jpegQuality,
                                in: 0.70...1.0,
                                step: 0.02
                            )
                            .onChange(of: viewModel.exportConfiguration.jpegQuality) { _, _ in
                                Task { await viewModel.generateFullResolutionExport() }
                            }
                        }
                    }
                }

                Section("Resolución Completa (Full-Res)") {
                    if let size = viewModel.fullResOutputSize {
                        LabeledContent(
                            "Dimensiones",
                            value: "\(Int(size.width)) × \(Int(size.height)) px"
                        )
                    }
                    LabeledContent("Relación de Aspecto", value: viewModel.parameters.framing.aspectRatio.displayName)

                    if let artifact = viewModel.exportedArtifact {
                        LabeledContent(
                            "Tamaño estimado",
                            value: ByteCountFormatter.string(fromByteCount: Int64(artifact.byteCount), countStyle: .file)
                        )
                    } else if viewModel.isExporting {
                        HStack {
                            ProgressView()
                            Text("Renderizando Full-Res en GPU...")
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                if let error = viewModel.exportError {
                    Section {
                        Label(error.localizedDescription, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                    }
                }

                if viewModel.didSaveToPhotos {
                    Section {
                        Label("Imagen guardada en tu Fototeca", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(StudioTheme.accent)
                    }
                }

                Section {
                    Button {
                        StudioHaptics.mediumImpact()
                        Task { await viewModel.saveExportToPhotoLibrary() }
                    } label: {
                        HStack {
                            Spacer()
                            if viewModel.isSavingToPhotos {
                                ProgressView()
                                    .tint(StudioTheme.onAccent)
                                    .padding(.trailing, 6)
                            }
                            Label("Guardar en Fototeca", systemImage: "square.and.arrow.down")
                                .font(.system(size: 15, weight: .bold))
                            Spacer()
                        }
                        .foregroundStyle(StudioTheme.onAccent)
                        .padding(.vertical, 6)
                    }
                    .listRowBackground(StudioTheme.accent)
                    .disabled(viewModel.isExporting || viewModel.isSavingToPhotos)

                    if let artifact = viewModel.exportedArtifact {
                        ShareLink(
                            item: artifact.fileURL,
                            subject: Text("Foto de Producto — ZocoGraph"),
                            message: Text("Creada con ZocoGraph")
                        ) {
                            HStack {
                                Spacer()
                                Label("Compartir Imagen", systemImage: "square.and.arrow.up")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(StudioTheme.textPrimary)
                                Spacer()
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(StudioTheme.background)
            .tint(StudioTheme.accent)
            .navigationTitle("Exportar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cerrar") { dismiss() }
                }
            }
            .task {
                viewModel.prepareExportSheet()
                await viewModel.generateFullResolutionExport()
            }
        }
    }
}
