import PhotosUI
import ProductMeasurementParser
import SwiftData
import SwiftUI
import WearIQCore

/// The Check tab. Entry point for identifying a garment: product link, barcode, size chart
/// photo or manual entry (every route ends in a `GarmentDraft` the user can complete),
/// followed by what is waiting on the shopper and the latest checks.
struct ScanEntryView: View {
    @State private var linkText = ""
    @State private var linkTask: Task<Void, Never>?
    private var loadingLink: Bool { linkTask != nil }
    @FocusState private var editingLink: Bool
    @State private var linkError: String?
    @State private var failedLinkURL: URL?
    @State private var showBarcode = false
    @State private var barcodeError: String?
    @State private var lookingUpBarcode = false
    @State private var photoItem: PhotosPickerItem?
    @State private var readingPhoto = false
    @State private var photoError: String?
    @State private var route: DraftRoute?
    @State private var showQuickCheck = false
    @State private var quickCheckBarcode: String?
    /// A link is on the clipboard (from the share sheet's fallback, or copied in a store
    /// app): offered with the system paste button, which reads it without a prompt.
    @State private var clipboardHasLink = false
    @Environment(\.scenePhase) private var scenePhase

    @Environment(AppContainer.self) private var container
    @Query(sort: \SavedAnalysis.createdAt, order: .reverse) private var analyses: [SavedAnalysis]
    @State private var remaining = 0
    @ScaledMetric(relativeTo: .largeTitle) private var heroSize: CGFloat = 50
    /// The checks of whoever the app is shopping for.
    private var mine: [SavedAnalysis] { analyses.filter { $0.personID == container.activePersonID } }
    private let productService: ProductDataServicing = ProductDataService()
    private let barcodeLookup: BarcodeLookupServicing = UPCItemDBLookup()

    struct DraftRoute: Hashable, Identifiable {
        let id = UUID()
        let draft: GarmentDraft
        var autoAnalyze = false
        static func == (a: Self, b: Self) -> Bool { a.id == b.id }
        func hash(into h: inout Hasher) { h.combine(id) }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: Theme.Spacing.m) {
                ActivePersonBanner()
                Text("Will it fit you?")
                    .font(.numeral(heroSize))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, Theme.Spacing.m)
                    .accessibilityAddTraits(.isHeader)
                linkCard
                HStack(spacing: Theme.Spacing.m) {
                    barcodeTile
                    photoTile
                }
                .disabled(loadingLink || readingPhoto || lookingUpBarcode)
                quickTile
                    .disabled(loadingLink || readingPhoto || lookingUpBarcode)
                statusMessages
                PendingPurchasesCard()
                // Until Safari has seen something, the tip says how; then the card shows it.
                if analyses.contains(where: { $0.fromSafari == true }) { ShoppingMemoryCard() }
                WeightChangeCard()
                if !mine.isEmpty { recentCard }
                if !analyses.contains(where: { $0.fromSafari == true }) { safariTip }
            }
            .padding(Theme.Spacing.m)
        }
        .background(ScreenBackdrop())
        .safeAreaInset(edge: .bottom) { BannerAdSlot() }
        .floatingTabBar()
        .navigationTitle("Check")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { quotaPill }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: analyses.count)
        .task {
            // Entitlements first, so a subscriber is never asked for ad consent.
            await container.subscriptions.refreshEntitlements()
            await container.ads.prepare(isPremium: container.isPremium)
        }
        // The quota store isn't observable; refresh whenever the screen shows or a new analysis lands.
        .onAppear { remaining = container.quota.remaining() }
        .onChange(of: analyses.count) { remaining = container.quota.remaining() }
        #if DEBUG
        .navigationDestination(isPresented: .constant(DemoMode.opensResult)) { DemoResultView() }
        // Its rows link on, which a constantly presented destination doesn't survive.
        .fullScreenCover(isPresented: .constant(DemoMode.opensHistory)) { NavigationStack { ScanHistoryView() } }
        .fullScreenCover(isPresented: .constant(DemoMode.opensAvatar)) { DemoAvatarView() }
        .sheet(isPresented: .constant(DemoMode.opensPaywall)) { PaywallView(reason: "Style is part of Premium.") }
        #endif
        .navigationDestination(item: $route) { GarmentDraftView(draft: $0.draft, autoAnalyze: $0.autoAnalyze) }
        .fullScreenCover(isPresented: $showBarcode) { barcodeSheet }
        .sheet(isPresented: $showQuickCheck) {
            QuickCheckSheet(barcode: quickCheckBarcode) { draft in
                draft.fillStandardChart(fallbackAudience: profileAudience)
                open(draft, autoAnalyze: true)
            }
        }
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task { await readPhoto(item) }
        }
        // Not `.task(id:)`: clearing the pending link changes the id, which would cancel
        // the very load it started (the shared link then showed a "cancelled" warning).
        .onAppear {
            checkSharedLink()
            clipboardHasLink = UIPasteboard.general.hasURLs
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { clipboardHasLink = UIPasteboard.general.hasURLs }
        }
        .onDisappear { cancelLink() }
    }

    // MARK: Cards

    private var quotaPill: some View {
        Group {
            if container.isPremium {
                Text("Unlimited")
            } else {
                Text("\(remaining) left today").contentTransition(.numericText())
            }
        }
        .font(.footnote)
        .monospacedDigit()
        .foregroundStyle(.secondary)
        .fixedSize()
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Theme.cardBackground, in: Capsule())
    }

    /// The one place to start: paste or type a link; a copied link is a single tap.
    private var linkCard: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            Text("Product link")
                .font(.footnote)
                .foregroundStyle(.secondary)
            if clipboardHasLink, linkText.isEmpty, !loadingLink {
                PasteButton(payloadType: String.self) { strings in
                    guard let s = strings.first else { return }
                    clipboardHasLink = false
                    linkText = s
                    startLink()
                }
                .buttonBorderShape(.capsule)
                .tint(Theme.accentFill)
                .foregroundStyle(Theme.onAccent)
            }
            HStack(spacing: Theme.Spacing.s) {
                Image(systemName: "link").foregroundStyle(.secondary)
                TextField("https://…", text: $linkText)
                    .focused($editingLink)
                    .disabled(loadingLink)
                    .submitLabel(.go)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit { startLink() }
                if !linkText.isEmpty && !loadingLink {
                    Button { linkText = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Clear link")
                }
            }
            .onChange(of: linkText) { _, _ in linkError = nil; failedLinkURL = nil }
            .padding(.horizontal, 14)
            .frame(minHeight: 48)
            .background(Color.black.opacity(0.3), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.1), lineWidth: 1)
                    .allowsHitTesting(false)
            }
            Button {
                if loadingLink {
                    cancelLink()
                } else if linkText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    editingLink = true
                } else {
                    startLink()
                }
            } label: {
                if loadingLink {
                    Label("Cancel", systemImage: "xmark.circle")
                } else {
                    Text("Find my size")
                }
            }
            .buttonStyle(.primary)
            .disabled(readingPhoto || lookingUpBarcode)
            if loadingLink {
                HStack {
                    ProgressView()
                    Text("Reading sizes, fabric and measurements…").font(.subheadline)
                }
            }
            if let linkError {
                Label(linkError, systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline)
                    .foregroundStyle(Theme.warning)
                Button("Continue with this link") {
                    var info = ProductInfo()
                    info.pageURL = failedLinkURL
                    open(GarmentDraft(info: info))
                }
                .font(.subheadline.weight(.semibold))
                .disabled(failedLinkURL == nil)
            }
        }
        .padding(Theme.Spacing.m + 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass()
    }

    private var quickTile: some View {
        Button {
            quickCheckBarcode = nil
            showQuickCheck = true
        } label: {
            tile("Quick check", symbol: "bolt.fill", busy: false)
        }
        .buttonStyle(.pressable)
    }

    private var recentCard: some View {
        Card {
            HStack {
                Text("Recent analyses").font(.headline)
                Spacer()
                NavigationLink("See all") { ScanHistoryView() }
            }
            ForEach(mine.prefix(3)) { saved in
                NavigationLink {
                    FitResultView(saved: saved)
                } label: {
                    ScanHistoryRow(saved: saved)
                }
                .foregroundStyle(.primary)
            }
        }
    }

    /// Even simpler: the Safari extension sizes garments while browsing.
    private var safariTip: some View {
        NavigationLink {
            ShoppingMemoryView()
        } label: {
            HStack(spacing: Theme.Spacing.m) {
                Image(systemName: "safari.fill").font(.title2).foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text("No pasting with Safari").font(.subheadline.weight(.semibold))
                    Text("Turn on the WearIQ extension and your size shows on every clothing page.")
                        .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary)
            }
            .padding(Theme.Spacing.m)
            .glass()
        }
        .buttonStyle(.plain)
    }

    /// A small glass option under the link card.
    private func tile(_ title: LocalizedStringKey, symbol: String, busy: Bool) -> some View {
        HStack(spacing: Theme.Spacing.s) {
            if busy { ProgressView() } else { Image(systemName: symbol).font(.title3) }
            Text(title).font(.footnote.weight(.medium)).multilineTextAlignment(.leading)
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .glass(18)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var barcodeTile: some View {
        if BarcodeScannerView.isSupported {
            Button {
                Task {
                    if await BarcodeScannerView.requestAccess() {
                        showBarcode = true
                    } else {
                        barcodeError = String(localized: "Camera access is off. Allow it in Settings to scan barcodes.")
                    }
                }
            } label: {
                tile("Barcode", symbol: "barcode.viewfinder", busy: lookingUpBarcode)
            }
            .buttonStyle(.pressable)
        }
    }

    private var photoTile: some View {
        PhotosPicker(selection: $photoItem, matching: .images) {
            tile("Chart photo", symbol: "text.viewfinder", busy: readingPhoto)
        }
        .buttonStyle(.plain)
        .disabled(readingPhoto)
    }

    @ViewBuilder
    private var statusMessages: some View {
        ForEach([barcodeError, photoError].compactMap { $0 }, id: \.self) { message in
            Label(message, systemImage: "exclamationmark.triangle")
                .font(.subheadline).foregroundStyle(Theme.warning)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var barcodeSheet: some View {
        NavigationStack {
            BarcodeScannerView { code in
                showBarcode = false
                Task { await openBarcode(code) }
            }
            .ignoresSafeArea()
            .navigationTitle("Scan a barcode")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { showBarcode = false } }
            }
        }
    }

    // MARK: Actions

    /// With `autoAnalyze` the fit analysis runs as soon as the chart is complete, so a
    /// pasted link goes straight to the result; the draft stays one tap back for edits.
    private func open(_ draft: GarmentDraft, autoAnalyze: Bool = false) {
        route = DraftRoute(draft: draft, autoAnalyze: autoAnalyze)
    }

    private var profileAudience: GarmentAudience? {
        switch BodySex(rawValue: UserDefaults.standard.string(forKey: "bodySex") ?? "") {
        case .male: .men
        case .female: .women
        case nil: nil
        }
    }

    /// A link shared from a store app: checked like a pasted one, straight away.
    private func checkSharedLink() {
        guard let link = container.pendingProductLink else { return }
        cancelLink()
        container.pendingProductLink = nil
        route = nil
        linkText = link.absoluteString
        startLink(retries: 1)
    }

    private func cancelLink() {
        linkTask?.cancel()
        linkTask = nil
    }

    private func startLink(retries: Int = 0) {
        guard linkTask == nil else { return }
        editingLink = false
        linkTask = Task { @MainActor in
            guard !Task.isCancelled else { return }
            await loadLink(retries: retries)
            if !Task.isCancelled { linkTask = nil }
        }
    }

    /// `retries`: a shared link arrives while the app is still waking up, when the first
    /// request can fail on a network that isn't up yet; it is tried again before warning.
    private func loadLink(retries: Int = 0) async {
        linkError = nil
        failedLinkURL = nil
        guard let url = ProductDataService.normalizedURL(from: linkText) else {
            linkError = ProductDataError.invalidURL.localizedDescription
            return
        }
        do {
            let lookup = try await productService.product(at: url)
            try Task.checkCancellation()
            let draft = GarmentDraft(info: lookup.info)
            if let chart = lookup.chart {
                draft.applyStoreChart(chart, fallbackAudience: profileAudience)
            } else if !draft.fillStandardChart(fallbackAudience: profileAudience) {
                // Unknown size labels: start the table with them so only numbers are missing.
                lookup.info.availableSizes.forEach { draft.addSize(label: $0) }
            }
            open(draft, autoAnalyze: true)
            linkText = ""
        } catch is CancellationError {
            return
        } catch let error as URLError where error.code == .cancelled {
            return
        } catch {
            if retries > 0 {
                try? await Task.sleep(for: .seconds(1.5))
                guard !Task.isCancelled else { return }
                return await loadLink(retries: retries - 1)
            }
            guard !Task.isCancelled else { return }
            failedLinkURL = url
            linkError = error.localizedDescription
        }
    }

    private func openBarcode(_ code: String) async {
        barcodeError = nil
        lookingUpBarcode = true
        defer { lookingUpBarcode = false }
        var info = ProductInfo()
        info.gtin = code
        if case let .found(name, brand, imageURL) = await barcodeLookup.product(forGTIN: code) {
            info.name = name
            info.brand = brand
            info.imageURL = imageURL
            info.category = name.flatMap(GarmentClassifier.category(from:))
            info.fitStyle = name.flatMap(GarmentClassifier.fitStyle(from:))
            info.audience = name.flatMap(GarmentClassifier.audience(from:))
        }
        guard info.category != nil else {
            // Unknown product: ask only what's on the tag instead of showing an empty form.
            quickCheckBarcode = code
            showQuickCheck = true
            return
        }
        let draft = GarmentDraft(info: info)
        draft.fillStandardChart(fallbackAudience: profileAudience)
        open(draft, autoAnalyze: true)
    }

    private func readPhoto(_ item: PhotosPickerItem) async {
        photoError = nil
        readingPhoto = true
        defer { readingPhoto = false; photoItem = nil }
        do {
            guard let data = try await item.loadTransferable(type: Data.self), let image = UIImage(data: data) else {
                throw OCRError.unreadableImage
            }
            let draft = GarmentDraft()
            draft.apply(try await OCRService().readSections(from: image, fit: nil), source: .photo)
            open(draft)
        } catch {
            photoError = error.localizedDescription
        }
    }
}

#if DEBUG
/// Opens the newest saved analysis, for the screenshot of a fit result.
private struct DemoResultView: View {
    @Query(sort: \SavedAnalysis.createdAt, order: .reverse) private var analyses: [SavedAnalysis]

    var body: some View {
        if let saved = analyses.first { FitResultView(saved: saved) }
    }
}

/// An outfit on the avatar: the jeans with the tee, as the store images show it.
private struct DemoAvatarView: View {
    @Query(sort: \SavedAnalysis.createdAt, order: .reverse) private var analyses: [SavedAnalysis]

    var body: some View {
        if let main = analyses.first(where: { $0.productKey == "demo-jeans" }) ?? analyses.first,
           let spec = main.spec, let analysis = main.analysis, let size = analysis.recommendedSize?.label {
            AvatarFitView(analysis: analysis, spec: spec, sizeLabel: size, material: main.material,
                          productName: main.productName, imageURL: main.imageURL, startingCompanion: tee)
        }
    }

    private var tee: AvatarFitView.Companion? {
        guard let t = analyses.first(where: { $0.productKey == "demo-tee" }), let spec = t.spec, let analysis = t.analysis,
              let size = analysis.recommendedSize?.label else { return nil }
        return AvatarFitView.Companion(key: t.productKey, name: t.productName ?? "", spec: spec, analysis: analysis,
                                       material: t.material, size: size)
    }
}
#endif

#Preview {
    NavigationStack { ScanEntryView() }
        .environment(AppContainer.preview())
        .modelContainer(AppContainer.preview().modelContainer)
}
