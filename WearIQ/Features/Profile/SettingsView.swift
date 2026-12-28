import AvatarEngine
import SwiftUI

/// The app's settings, behind the gear on the "Me" tab.
struct SettingsView: View {
    @Environment(AppContainer.self) private var container
    @Environment(\.openURL) private var openURL

    /// The language the app is shown in, in that language ("English", "Türkçe").
    static var languageName: String {
        let code = Bundle.main.preferredLocalizations.first ?? "en"
        return Locale(identifier: code).localizedString(forLanguageCode: code)?.capitalized(with: Locale(identifier: code)) ?? code
    }
    @State private var confirmDelete = false
    @State private var deleteError: String?
    @State private var showPaywall = false
    @AppStorage("soundsEnabled") private var soundsEnabled = true
    @AppStorage("outfitReminder") private var outfitReminder = false
    @State private var notificationsOff = false
    @State private var restoreMessage: String?

    var body: some View {
        List {
            HealthWeightSection()
            CloudBackupSection()
            Section("Sounds and reminders") {
                Toggle("Interface sounds", isOn: $soundsEnabled)
                Toggle("Morning outfit reminder", isOn: $outfitReminder)
                    .onChange(of: outfitReminder) { _, on in
                        Task {
                            if await !OutfitReminder.set(on) {
                                outfitReminder = false
                                notificationsOff = true
                            }
                        }
                    }
            }
            SizeRegionSection()
            Section {
                // iOS keeps a language per app (English or Turkish) in the app's own
                // settings page; the voice guidance follows it too.
                LabeledContent("Language", value: Self.languageName)
                Button("Change language") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
            } header: {
                Text("Language")
            } footer: {
                Text("WearIQ is in English and Turkish. The language is chosen in the app's settings.")
            }
            Section("Subscription") {
                if container.isPremium {
                    Label("Premium is active", systemImage: "crown.fill")
                    Link("Manage subscription", destination: URL(string: "https://apps.apple.com/account/subscriptions")!)
                } else {
                    Button("Get Premium") { showPaywall = true }
                }
                Button("Restore purchases") {
                    Task {
                        await container.subscriptions.restore()
                        restoreMessage = container.subscriptions.lastError.map { _ in
                            String(localized: "Purchases couldn't be restored. Check your connection and try again.")
                        } ?? (container.isPremium ? String(localized: "Premium is active again.")
                              : String(localized: "No active subscription was found for this Apple Account."))
                        container.subscriptions.lastError = nil
                    }
                }
            }
            Section("Privacy") {
                Label("Photos are processed on this device and are not uploaded.", systemImage: "lock.shield")
                Link("Privacy policy", destination: URL(string: "https://niinova22-blip.github.io/WearIQ/privacy.html")!)
                Label("Your measurements are never shared with advertisers.", systemImage: "hand.raised")
                if container.ads.privacyOptionsRequired && !container.isPremium {
                    Button {
                        Task { await container.ads.presentPrivacyOptions() }
                    } label: {
                        Label("Ad privacy choices", systemImage: "slider.horizontal.3")
                    }
                }
            }
            Section {
                NavigationLink("Acknowledgements") { AcknowledgementsView() }
            }
            // Testers' tools: never in a store build.
            if TesterBuild.isActive {
                Section {
                    NavigationLink("Measurement validation") { ValidationView() }
                    NavigationLink { TesterPanelView() } label: { Label("Test panel", systemImage: "testtube.2") }
                }
            }
            Section {
                Button("Delete all my data", role: .destructive) { confirmDelete = true }
            } footer: {
                Text("Removes your measurements, checks, wardrobe, style and the people you shop for from this device, from iCloud and from the Safari extension.")
            }
        }
        .themedList()
        .navigationTitle("Settings")
        .sheet(isPresented: $showPaywall) { PaywallView() }
        .confirmationDialog("Delete all your data?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                do { try container.deleteAllPersonalData() } catch { deleteError = error.localizedDescription }
            }
        } message: {
            Text("This can't be undone.")
        }
        .alert("Notifications are off", isPresented: $notificationsOff) {
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
            Button("OK", role: .cancel) {}
        } message: {
            Text("Allow notifications for WearIQ in Settings to get the morning reminder.")
        }
        .alert("Restore purchases", isPresented: .constant(restoreMessage != nil)) {
            Button("OK") { restoreMessage = nil }
        } message: {
            Text(restoreMessage ?? "")
        }
        .alert("Couldn't delete data", isPresented: .constant(deleteError != nil)) {
            Button("OK") { deleteError = nil }
        } message: {
            Text(deleteError ?? "")
        }
    }
}

#Preview {
    NavigationStack { SettingsView() }
        .environment(AppContainer.preview())
}

/// Open-source work and public data the app is built on, with the licences that ask to
/// travel with it.
struct AcknowledgementsView: View {
    var body: some View {
        List {
            Section {
                Text("The 3D body is shaped with NVIDIA's SOMA-X body model, learned from thousands of body scans. Copyright NVIDIA Corporation, Apache License 2.0.")
                if let text = AvatarNotices.somaLicense {
                    NavigationLink("Apache License 2.0") {
                        ScrollView { Text(text).font(.caption.monospaced()).padding() }
                            .navigationTitle("Apache License 2.0")
                    }
                }
            } header: {
                Text("SOMA-X")
            }
            Section {
                Text("Measurement estimates use the public ANSUR II anthropometric survey (US Army) and NHANES (US CDC).")
            } header: {
                Text("Body measurement data")
            }
            Section {
                Text("The scan's voice was recorded with the open Chatterbox speech model (Resemble AI, MIT License).")
            } header: {
                Text("Voice")
            }
        }
        .themedList()
        .navigationTitle("Acknowledgements")
    }
}
