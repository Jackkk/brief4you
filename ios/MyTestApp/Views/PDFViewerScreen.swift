import PDFKit
import SwiftUI

/// A stored PDF, downloaded with the sign-in token into a private temporary file and shown in the app.
/// The copy is deleted when the viewer closes.
struct PDFViewerScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let link: SavedLink

    private enum Phase {
        case loading
        case shown(URL, PDFDocument)
        case failed(String)
    }

    @State private var phase: Phase = .loading
    @State private var page = 1

    var body: some View {
        NavigationStack {
            content
                .background(Theme.background)
                .navigationTitle(link.displayName)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(L("Done")) { dismiss() }
                            .accessibilityIdentifier("closePDF")
                    }
                    if case .shown(let file, _) = phase {
                        ToolbarItem(placement: .primaryAction) {
                            ShareLink(item: file) {
                                Label(L("Share or save"), systemImage: "square.and.arrow.up")
                            }
                            .accessibilityIdentifier("sharePDF")
                        }
                    }
                }
        }
        .environment(\.locale, model.language.locale)
        .task { await load() }
        .onDisappear { DocumentFiles.clear() }
    }

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .loading:
            VStack(spacing: 10) {
                ProgressView()
                Text(L("Opening the PDF…"))
                    .font(.subheadline)
                    .foregroundStyle(Theme.muted)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("pdfLoading")
        case .failed(let message):
            VStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.title)
                    .foregroundStyle(Theme.danger)
                    .accessibilityHidden(true)
                Text(message)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Theme.text)
                    .accessibilityIdentifier("pdfError")
                Button(L("Retry")) { Task { await load() } }
                    .buttonStyle(.web(.secondary, small: false))
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .shown(_, let document):
            PDFKitView(document: document, page: $page)
                .ignoresSafeArea(edges: .bottom)
                .accessibilityIdentifier("pdfView")
                .overlay(alignment: .bottom) {
                    if document.pageCount > 1 {
                        Text(L("Page \(page) of \(document.pageCount)"))
                            .font(.footnote.monospacedDigit().weight(.medium))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .foregroundStyle(.white)
                            .background(.black.opacity(0.65), in: Capsule())
                            .padding(.bottom, 12)
                            .accessibilityIdentifier("pdfPageIndicator")
                    }
                }
        }
    }

    private func load() async {
        phase = .loading
        do {
            let file = try await LinksAPI.downloadDocument(link)
            guard let document = PDFDocument(url: file), document.pageCount > 0 else {
                DocumentFiles.remove(file)
                phase = .failed(L("This PDF can't be shown on this iPhone."))
                return
            }
            page = 1
            phase = .shown(file, document)
        } catch {
            phase = .failed(model.handle(error))
        }
    }
}

/// PDFKit's page view: zoom, scroll, text selection and VoiceOver come from the system.
private struct PDFKitView: UIViewRepresentable {
    let document: PDFDocument
    @Binding var page: Int

    func makeCoordinator() -> Coordinator { Coordinator(page: $page) }

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.document = document
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.backgroundColor = UIColor(Theme.background)
        context.coordinator.observe(view)
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        if view.document !== document { view.document = document }
    }

    @MainActor
    final class Coordinator: NSObject {
        private let page: Binding<Int>

        init(page: Binding<Int>) {
            self.page = page
        }

        func observe(_ view: PDFView) {
            NotificationCenter.default.addObserver(
                self, selector: #selector(pageChanged(_:)), name: .PDFViewPageChanged, object: view)
        }

        @objc private func pageChanged(_ notification: Notification) {
            guard let view = notification.object as? PDFView,
                  let current = view.currentPage, let document = view.document else { return }
            page.wrappedValue = document.index(for: current) + 1
        }
    }
}
