# WearIQ UI redesign plan

Mockups (the design): C:\Users\niino\AppData\Local\Temp\claude\s\551014087702\scratchpad\mockups\index.html. "Between two sizes" is AMBER, not red.

## Rules for every task
- One commit per task. The app target cannot compile on Windows; CI compiles it. iOS 17 APIs only: no `glassEffect`, `Tab {}`, `onScrollGeometryChange`.
- New strings go by hand into `Localizable.xcstrings` in its one-line format with a `tr` value (every key has one). Check with Python that the JSON parses, every key has `tr`, and each new literal exists as a key.
- XcodeGen globs `WearIQ/`: new files need no project edit.

## Task 1: Theme only, no layout change
- `project.yml`: `UIUserInterfaceStyle: Dark` in the WearIQ target's `info.properties`. `AccentColor.colorset`: F2F3F2 in both appearances.
- `Core/DesignSystem/Theme.swift`: keep every token name and type. screenBackground 090A0A, cardBackground white 0.07, hairline white 0.08, accentFill F2F3F2, good 52D69A, warning E0A84A, bad FF5F55, cornerRadius 24. Add `onAccent` 0A0B0B, `ScreenBackdrop` (base plus two RadialGradients, ignores safe area), `View.themedList()` (`.scrollContentBackground(.hidden).background(ScreenBackdrop())`), `View.glass(_ radius:)` (white 0.09 to 0.035 gradient plus hairline), `Font.numeral(_ size:)` (system, thin), `GhostButtonStyle`. `Card` uses `glass`; `PrimaryButtonStyle` uses `onAccent`.
- `WearIQApp.swift`: system navigation title fonts instead of serif.
- Trap: white text on the now-white accent must become `Theme.onAccent`. Search every `.white` / accent-filled button (QuickCheckSheet, ProfileSetupFlow, ScanTutorialView, FitResultView, OnboardingView, StyleAssistantView, WardrobeView, PaywallView incl. its badges, HomeView, ScanEntryView). `.borderedProminent` buttons get `.foregroundStyle(Theme.onAccent)` (HomeCards, WardrobeView, FlatLayMeasureView, ARScaleSession).
- Status literals `.green`/`.red` become `Theme.good`/`bad`. Leave garment swatches and `ZoneTension` colours (they are data). BodyScanning: colours and drop `design: .serif` only.

## Task 2: Three tabs; Check; Wardrobe + Style
- `App/RootView.swift`: `enum AppTab { case check, wardrobe, me }`; keep `TabView(selection:)`, `.toolbar(.hidden, for: .tabBar)` on each NavigationStack. Pass a `Binding<AppTab>?` through an EnvironmentKey applied inside the `.sheet` modifiers. Re-selecting the current tab bumps a per-tab counter used as `.id()` (pop to root). `pendingProductLink`: select .check and bump its id; remove ScanEntryView's own `.onChange` (its `onAppear` picks the link up). Me shows the existing ProfileView until Task 4.
- New `App/FloatingTabBar.swift`: `View.floatingTabBar()` = `.safeAreaInset(edge: .bottom)` capsule, drawn only when the environment binding exists; applied inside each root screen (after any BannerAdSlot inset) and on FitResultView. Identifiers `tab.check`, `tab.wardrobe`, `tab.me` on the buttons; localized accessibility labels; `.isSelected`.
- `ScanEntryView.swift` (same type name) becomes Check: inline title "Check", quota pill in toolbar, thin hero "Will it fit you?", glass link card (keep PasteButton, cancel, error, "Continue with this link"), barcode and chart-photo tiles, "Quick check" row, Safari tip. Move from HomeView: ActivePersonBanner, PendingPurchasesCard, ShoppingMemoryCard, WeightChangeCard, recent card ("Recent analyses", "See all"), ad `.task`, `remaining` refresh, BannerAdSlot. Move RootView's DEBUG modifiers here. Delete HomeView.swift; keep HomeCards.swift.
- New `Features/Wardrobe/ClosetView.swift`: segmented Picker "Clothes"/"Style" switching WardrobeView and StyleAssistantView (remove their navigationTitle; each keeps its toolbar and premium gate; DEBUG initial segment from `DemoMode.screen == "style"`).
- `DemoMode.swift`: wardrobe/style go to .wardrobe; profile/passport/memory/body to .me; rest to .check.
- Strings: Check/Kontrol, Clothes/Kıyafetler, Find my size/Bedenimi bul, "%lld left today"/"Bugün %lld hak"; "Will it fit you?" tr "Üstüne olur mu?"; reword texts naming old tabs (GarmentDraftView, OutfitReminder, PaywallView).
- `UserJourneyUITests.swift`: `app.tabBars.buttons[…]` becomes `app.buttons["tab.…"].firstMatch`; Style via `app.segmentedControls.buttons["Style"]` then assert "Your personal stylist". Keep `quickCheckSubmit`, "Quick check", "Will it fit you?", "Recent analyses".

## Task 3: Result screen
- `FitResultView.swift`: stored `analysis` renamed `original`; `@State private var rechecked: FitAnalysis?`; computed `analysis = rechecked ?? original`; init signature unchanged. Visible in order: product name and person badge; "Recommended size" with the size about 112 pt thin (`lineLimit(1)`, `minimumScaleFactor(0.4)`), "M / L" for `.between` best first; three-segment confidence meter with `confidence.title`; one reason then the tag comparison (UI test needs "tag"); between card (amber dot); "See it on my avatar"; Details toggle id `result.details`.
- Never hide under details: insufficient-data text, "Not saved…", noSizeFits (red), the from-estimates sentence.
- Details inline (so `selectedLabel` stays shared): size picker, regions, DecisionSummaryLine, explanation, region equivalent, chart note, return risk, style, brand, cut, fabric, reference, wardrobe comparison, actions (keep `remainingChecks`), purchase feedback. Keep title, review prompt, sounds, sheets.
- `FitExplanation.swift`: add `reason(for:size:category:)`: no fit or insufficient data gives the existing `text(for:)`; else the `wearNote` of the first non-ideal region (bottoms: waist, hip, thigh, inseam; others: chest, shoulder, waist, sleeve), else the first ideal one.
- New `FitAnalysis/BetweenSizesCard.swift`: offers the first of those dimensions whose source isn't `.manual`; hidden when spec is nil or none left. Add: `MeasurementReviewModel.setManual` (keeps range checks and tape calibration), insert StoredBodyProfile, `container.fitEngine.analyze(body:garment:preference:)` with the stored fitPreference, set `rechecked` and `selectedLabel`, update the matching SavedAnalysis.analysisData; bypasses the coordinator (no check used). Turkish copy without suffix traps: "Mezurayla ölç: %@. Kararı netleştirelim."
- Unit tests in WearIQTests for `reason` (fits, tight, between, none fits, insufficient). UI test also opens `result.details`.

## Task 4: Me and Settings
- New `Features/Profile/MeView.swift` (ScrollView): avatar stage with height, 2x2 grid (chest, waist, hip, inseam with ±), "All measurements" opening MeasurementReviewView, "Scan again"; rows Size passport, Shopping memory, Measurement changes, Shopping for (`List { PeopleSection() }`), Your sizes by brand (+ FitRecordSection). No profile: "Set up" opens ProfileSetupFlow. Move DEBUG destinations here. Gear id `me.settings`.
- Avatar stage: reuse AvatarCanvas with AvatarViews' detached preview-then-full build; skip rebuild if measurements unchanged; remove canvas on disappear; `.allowsHitTesting(false)`; wrapped in NavigationLink to AvatarEditorView labelled "My 3D avatar".
- `ProfileView.swift` becomes `SettingsView`: Health, backup, sounds, size system, language, subscription, privacy, acknowledgements, tester tools, delete, with alerts; `themedList()` here and on other pushed Lists.
- UI test: "Edit measurements" becomes "All measurements"; assert `app.sliders.firstMatch` for the 3D body; tap `me.settings` before "Interface sounds".

## Task 5: Store images
- `screenshots.yml`: drop `home` from the capture list; give `profile` a 30 s wait; drop the DM Serif download and pass Inter.ttf for both fonts.
- `scripts/store_shots.py`: near-black background with a faint green-grey glow, white headline, grey text, dark glass chips, neutral shadows and frame; headline weight Light, shrink lines wider than 1200 px; move the lower chip above the floating bar; remove both `home` slots (nine images).
- Run the script locally with Pillow on a downloaded raw/, then the workflow; review en and tr before any upload to App Store Connect.
