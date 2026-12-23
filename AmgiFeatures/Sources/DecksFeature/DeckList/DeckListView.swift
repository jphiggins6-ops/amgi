//
//  DeckListView.swift
//  DecksFeature
//
//  Created by Vladimir Gusev on 14.05.2026.
//

package import SwiftUI
package import AppCore
import AppShared
import UI
import Theme
import AnkiKit
import AnkiClients
import Dependencies
import Sharing
import BrowseFeature
import ReviewFeature

package struct DeckListView: View {
    private let onSwitchProfile: (AmgiAccount) async -> Void
    private let onSync: () -> Void
    private let onImport: () -> Void
    private let onOpenSettings: () -> Void
    @Dependency(\.collectionStore) private var store
    @Environment(\.scenePhase) private var scenePhase
    @State private var wentToBackground = false
    @State private var model: DeckListModel
    @State private var showCreateSheet = false
    /// The deck Add Card is open for.
    @State private var addCardDeck: DeckInfo?
    @State private var addCardProblem: String?
    @State private var showBrowse = false
    @State private var showFilteredDecks = false
    @State private var showMnemonics = false
    @State private var studyNow: DeckListModel.StudyNowLaunch?
    /// The Long Answers deck, open for study.
    @State private var longAnswers: LongAnswersLaunch?
    @State private var isBuildingStudyNow = false
    @State private var studyNowError: String?
    @State private var showTodaySummary = false
    /// Emptying Study Now after a session; a new session waits for it, or
    /// the late empty could clear the deck the new session just built.
    @State private var finishingStudyNow: Task<Void, Never>?
    @State private var renameTarget: DeckRowViewData?
    @State private var pendingDeck: DeckInfo?
    @State private var accounts = AccountStore.shared
    @Shared(.appStorage(AppearancePreferences.Keys.showProfileInToolbar))
    private var showProfileInToolbar = true

    package init(
        onSwitchProfile: @escaping (AmgiAccount) async -> Void,
        onSync: @escaping () -> Void,
        onImport: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void = {}
    ) {
        self.onSwitchProfile = onSwitchProfile
        self.onSync = onSync
        self.onImport = onImport
        self.onOpenSettings = onOpenSettings
        _model = State(initialValue: DeckListModel())
    }

    /// Preview / test seam — internal so the model stays module-private.
    init(
        model: DeckListModel,
        onSwitchProfile: @escaping (AmgiAccount) async -> Void = { _ in },
        onSync: @escaping () -> Void = {},
        onImport: @escaping () -> Void = {},
        onOpenSettings: @escaping () -> Void = {}
    ) {
        self.onSwitchProfile = onSwitchProfile
        self.onSync = onSync
        self.onImport = onImport
        self.onOpenSettings = onOpenSettings
        _model = State(initialValue: model)
    }

    package var body: some View {
        LibraryListContent(
            state: model.state,
            selectedDeckID: pendingDeck?.id.rawValue,
            // Pulling down syncs, as the Sync button does; the list reloads
            // again once the sync brings anything in.
            onRefresh: {
                onSync()
                await model.load()
            },
            onStartReviews: { Task { await startStudyNow(.reviews) } },
            onStartNew: { Task { await startStudyNow(.newCards) } },
            onStartLongAnswers: { startLongAnswers() },
            onStartNerveExam: { newCards in
                Task { await startStudyNow(newCards ? .nerveExamNew : .nerveExamReviews) }
            },
            onTapDeck: { row in pendingDeck = row.asDeckInfo },
            onDeleteDeck: { rawID in await model.delete(DeckID(rawID)) },
            onRenameDeck: { row in renameTarget = row },
            onCreateDeck: { showCreateSheet = true },
            onShowTodaySummary: { showTodaySummary = true }
        )
        .equatable()
        .navigationTitle("Library")
        .navigationDestination(item: $pendingDeck) { deck in
            DeckDetailView(deck: deck)
        }
        #if canImport(UIKit)
        .navigationDestination(isPresented: $showBrowse) {
            BrowseView()
        }
        #endif
        .navigationDestination(isPresented: $showFilteredDecks) {
            FilteredDeckPresetsView()
        }
        .navigationDestination(isPresented: $showMnemonics) {
            MnemonicInboxView()
        }
        .toolbar { toolbarContent }
        .fullScreenCover(item: $studyNow) { launch in
            ReviewView(deckId: launch.deckId, countsNewCardsAgainstHomeDecks: true, round: launch.round) {
                studyNow = nil
                let finishing = Task { await model.finishStudyNow(launch.deckId) }
                finishingStudyNow = finishing
                // The round that completes today's minimum is followed by
                // the day's summary, once the review screen has gone.
                if launch.round.finishesTheDay {
                    Task {
                        await finishing.value
                        guard await model.isDoneForToday() else { return }
                        try? await Task.sleep(for: .milliseconds(600))
                        showTodaySummary = true
                    }
                }
            }
        }
        .fullScreenCover(item: $longAnswers) { launch in
            // The deck itself, not a round of Study Now: its own preset
            // schedules it, new cards and all.
            ReviewView(deckId: launch.deckId) {
                longAnswers = nil
                guard launch.requiredBefore > 0 else { return }
                // The cards that were holding today up may be done now.
                Task {
                    guard await model.isDoneForToday() else { return }
                    try? await Task.sleep(for: .milliseconds(600))
                    showTodaySummary = true
                }
            }
        }
        .sheet(isPresented: $showTodaySummary, onDismiss: {
            Task { await model.load() }
        }) {
            TodaySummarySheet()
        }
        .alert(
            "Nothing to study",
            isPresented: Binding(get: { studyNowError != nil }, set: { if !$0 { studyNowError = nil } }),
            presenting: studyNowError
        ) { _ in
            Button("OK") {}
        } message: { message in
            Text(message)
        }
        #if canImport(UIKit)
        .sheet(item: $addCardDeck) { deck in
            AddNoteView(preselectedDeckId: deck.id) {}
        }
        #endif
        .alert(
            "Can’t add a card",
            isPresented: Binding(get: { addCardProblem != nil }, set: { if !$0 { addCardProblem = nil } }),
            presenting: addCardProblem
        ) { _ in
            Button("OK") {}
        } message: { problem in
            Text(problem)
        }
        .sheet(isPresented: $showCreateSheet) {
            CreateDeckSheet {
                showCreateSheet = false
            }
        }
        .sheet(item: $renameTarget) { row in
            RenameDeckSheet(deckId: DeckID(row.id), currentName: row.fullName) {
                renameTarget = nil
            }
        }
        .task(id: store.generation) { await model.load() }
        .onChange(of: scenePhase) { _, phase in
            // Back from the background, a new Anki day may have begun:
            // today's counts, and "done for today", start over.
            switch phase {
            case .background:
                wentToBackground = true
            case .active where wentToBackground:
                wentToBackground = false
                Task { await model.load() }
            default:
                break
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        if showsProfilePicker {
            ToolbarItem(placement: .navigation) {
                ProfilePickerMenu(onSwitch: onSwitchProfile)
            }
        }
        #if canImport(UIKit)
        // At the leading end: the trailing one is full on an iPhone.
        ToolbarItem(placement: .navigation) {
            Button {
                Task { await openAddCard() }
            } label: {
                Label("Add Card", systemImage: "rectangle.stack.badge.plus")
                    .labelStyle(.titleAndIcon)
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])
        }
        #endif
        ToolbarItem(placement: .primaryAction) {
            Button("Sync", systemImage: "arrow.triangle.2.circlepath", action: onSync)
                .keyboardShortcut("r", modifiers: .command)
        }
        ToolbarItem(placement: .primaryAction) {
            Button("New Deck", systemImage: "plus") {
                showCreateSheet = true
            }
            .keyboardShortcut("n", modifiers: .command)
        }
        ToolbarItem(placement: .primaryAction) {
            Menu {
                #if canImport(UIKit)
                Button {
                    showBrowse = true
                } label: {
                    Label("Browse Notes", systemImage: "doc.text")
                }
                #endif
                Button {
                    showFilteredDecks = true
                } label: {
                    Label("Filtered Decks…", systemImage: "line.3.horizontal.decrease.circle")
                }
                Button {
                    showMnemonics = true
                } label: {
                    Label("Mnemonics…", systemImage: "sparkles")
                }
                Button(action: onImport) {
                    Label("Import Deck or Text File…", systemImage: "square.and.arrow.down")
                }
                Divider()
                Button(action: onOpenSettings) {
                    Label("Settings", systemImage: "gearshape")
                }
            } label: {
                Label("More", systemImage: "ellipsis")
            }
        }
    }

    private func openAddCard() async {
        do {
            if let deck = try await model.addCardDeck() {
                addCardDeck = deck
            } else {
                addCardProblem = "There’s no deck named “\(DeckListModel.addCardDeckName)”. Sync if it’s on another device, or make it with the + button."
            }
        } catch {
            addCardProblem = error.localizedDescription
        }
    }

    private func startStudyNow(_ button: DeckListModel.StudyButton) async {
        guard !isBuildingStudyNow else { return }
        isBuildingStudyNow = true
        defer { isBuildingStudyNow = false }
        await finishingStudyNow?.value
        do {
            studyNow = try await model.prepareStudyNow(button)
        } catch {
            // Nothing left to gather: the engine refuses to build a filtered
            // deck from an empty search, and New throws before asking it.
            studyNowError = error.localizedDescription
        }
    }

    private func startLongAnswers() {
        guard let deckId = model.longAnswersDeckId else { return }
        guard case .loaded(_, let hero, _) = model.state,
              let counts = hero.longAnswers, counts.waiting > 0
        else {
            studyNowError = "Nothing in Long Answers is waiting. Add the cards that take a while to answer, the ones you write or draw out, to the Long Answers deck."
            return
        }
        longAnswers = LongAnswersLaunch(deckId: deckId, requiredBefore: counts.required)
    }

    private var showsProfilePicker: Bool {
        showProfileInToolbar && accounts.accounts.count > 1
    }
}

/// A study session of the Long Answers deck, and how many of its cards
/// were holding today's minimum up as it opened.
struct LongAnswersLaunch: Identifiable, Equatable {
    let deckId: DeckID
    let requiredBefore: Int

    var id: Int64 { deckId.rawValue }
}
