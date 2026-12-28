import SwiftUI
import UniformTypeIdentifiers

/// Imports a PDF, from the iPhone (Files, iCloud Drive…) or from a web address. The file is kept
/// privately on the server; Gemini then writes its summary like for a video.
struct PDFImportSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// The project the PDF goes into, when imported from a project page.
    var project: Project?

    @State private var address = ""
    @State private var isPicking = false
    @State private var isPreparing = false
    @State private var work: Task<Void, Never>?
    @State private var error: String?
    @FocusState private var isAddressFocused: Bool

    private var library: LibraryModel { model.library }
    private var isBusy: Bool { isPreparing || library.importStep != nil }
    private var trimmedAddress: String { address.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let project {
                        Label(L("It will be added to the project “\(project.name)”."), systemImage: "folder")
                            .font(.subheadline)
                            .foregroundStyle(Theme.muted)
                    }
                    if let error {
                        ErrorBanner(message: error) { self.error = nil }
                    }
                    deviceCard
                    addressCard
                    if isBusy {
                        progress
                    }
                    Label(L("Your PDFs are private: they are kept in your own storage and only you can open them. After the import, Gemini writes a summary, as for a video."),
                          systemImage: "lock")
                        .font(.footnote)
                        .foregroundStyle(Theme.muted)
                }
                .padding(16)
            }
            .background(Theme.background)
            .navigationTitle(L("Add a PDF"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("Cancel")) {
                        work?.cancel()
                        dismiss()
                    }
                }
            }
            .fileImporter(isPresented: $isPicking, allowedContentTypes: [.pdf]) { result in
                switch result {
                case .success(let url): upload(picked: url)
                case .failure(let failure): error = failure.localizedDescription
                }
            }
            .interactiveDismissDisabled(isBusy)
        }
        .environment(\.locale, model.language.locale)
    }

    private var deviceCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("From this iPhone"))
                .font(.headline)
            Text(L("A PDF from Files, iCloud Drive or another storage app."))
                .font(.subheadline)
                .foregroundStyle(Theme.muted)
            Button(L("Choose a PDF…"), action: choose)
                .buttonStyle(.primary)
                .disabled(isBusy)
                .accessibilityIdentifier("choosePDFButton")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private var addressCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("From a web address"))
                .font(.headline)
            Text(L("The server downloads the PDF and keeps its own copy."))
                .font(.subheadline)
                .foregroundStyle(Theme.muted)
            TextField(L("https://…/document.pdf"), text: $address)
                .keyboardType(.URL)
                .textContentType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .focused($isAddressFocused)
                .onSubmit(importAddress)
                .webField()
                .disabled(isBusy)
                .accessibilityIdentifier("pdfURLField")
            Button(L("Import"), action: importAddress)
                .buttonStyle(.web(.secondary, small: false))
                .disabled(isBusy || trimmedAddress.isEmpty)
                .accessibilityIdentifier("importPDFURLButton")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    @ViewBuilder
    private var progress: some View {
        VStack(alignment: .leading, spacing: 6) {
            switch library.importStep {
            case .uploading(let fraction?):
                ProgressView(value: fraction) {
                    Text(L("Sending the PDF…"))
                }
            case .uploading(nil):
                HStack(spacing: 8) {
                    ProgressView()
                    Text(L("Sending the PDF…"))
                }
            case .fetching:
                HStack(spacing: 8) {
                    ProgressView()
                    Text(L("The server is downloading the PDF…"))
                }
            case nil:
                HStack(spacing: 8) {
                    ProgressView()
                    Text(L("Preparing the file…"))
                }
            }
        }
        .font(.subheadline)
        .foregroundStyle(Theme.muted)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("pdfImportProgress")
    }

    private func choose() {
        error = nil
        #if DEBUG
        // UI tests can't drive the system file picker: they give a file instead.
        if let path = ProcessInfo.processInfo.environment["UITEST_PICKED_PDF"] {
            upload(picked: URL(filePath: path))
            return
        }
        #endif
        isPicking = true
    }

    private func upload(picked: URL) {
        let projectIDs = project.map { [$0.id] } ?? []
        isPreparing = true
        error = nil
        run {
            let copy: URL
            do {
                copy = try await Task.detached { try DocumentFiles.copyPicked(picked) }.value
            } catch {
                isPreparing = false
                throw error
            }
            isPreparing = false
            try await library.importPDF(file: copy, filename: picked.lastPathComponent, projectIDs: projectIDs, model)
        }
    }

    private func importAddress() {
        let value = trimmedAddress
        guard !value.isEmpty, !isBusy else { return }
        guard let url = URL(string: value), url.scheme?.lowercased() == "https" || url.scheme?.lowercased() == "http",
              url.host() != nil else {
            error = L("Enter a full web address, starting with https://")
            return
        }
        isAddressFocused = false
        error = nil
        let projectIDs = project.map { [$0.id] } ?? []
        run {
            try await library.importPDF(address: value, projectIDs: projectIDs, model)
        }
    }

    /// Runs an import; closes the sheet when it worked, shows the problem otherwise.
    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        work = Task {
            do {
                try await action()
                dismiss()
            } catch is CancellationError {
            } catch let failure as URLError where failure.code == .cancelled {
            } catch {
                self.error = model.handle(error)
            }
            work = nil
        }
    }
}
