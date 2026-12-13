//
//  NoteEditorView.swift
//  BrowseFeature
//
//  Created by Vladimir Gusev on 27.03.2026.
//

package import SwiftUI
package import AnkiKit
import Theme
#if canImport(UIKit)
import UIKit
#endif
import Foundation
import UniformTypeIdentifiers

/// Edit Note container: owns the toolbar (Paste and Save) and the transient
/// "Saved" toast, and drives a `NoteEditorModel` for the notetype lookup +
/// note write. The form is `NoteEditorContent`, bound to the model.
package struct NoteEditorView: View {
    @State private var model: NoteEditorModel
    let onSave: () -> Void

    @State private var showSavedConfirmation = false
    @State private var savedToastTask: Task<Void, Never>?

    package init(note: NoteRecord, onSave: @escaping () -> Void) {
        _model = State(initialValue: NoteEditorModel(note: note))
        self.onSave = onSave
    }

    package var body: some View {
        NoteEditorContent(model: model)
            .navigationTitle("Edit Note")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    // The system's paste button: one tap, and no "Allow
                    // Paste?" prompt, because iOS knows the tap was the
                    // user's. It greys itself out when there's nothing it
                    // can paste.
                    PasteButton(payloadType: PastedItem.self) { items in
                        Task { await paste(items) }
                    }
                    .labelStyle(.titleAndIcon)
                    .disabled(model.pasteTargetIndex == nil)
                    .accessibilityHint(pasteHint)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        savedToastTask = Task {
                            if await model.save() {
                                withAnimation(AmgiMotion.momentum) { showSavedConfirmation = true }
                                try? await Task.sleep(for: .seconds(1.5))
                                withAnimation(AmgiMotion.standard) { showSavedConfirmation = false }
                                onSave()
                            }
                        }
                    }
                    // Stay disabled across the "Saved" toast too — the model's
                    // isSaving flag clears the instant the write returns, but a
                    // second tap during the 1.5s toast would re-save and re-fire
                    // onSave (the pre-extraction save() held isSaving across the
                    // toast).
                    .disabled(model.isSaving || showSavedConfirmation)
                }
            }
            .overlay { savedToast }
            .sensoryFeedback(.success, trigger: model.pasteCount)
            .alert("Couldn't Paste", isPresented: pasteFailed) {
                Button("OK", role: .cancel) { model.pasteError = nil }
            } message: {
                Text(pasteErrorMessage)
            }
            .task { await model.loadNote() }
    }

    private var pasteHint: String {
        "Adds what you copied to the end of \(model.pasteTargetName ?? "the last field")"
    }

    private var pasteFailed: Binding<Bool> {
        Binding(
            get: { model.pasteError != nil },
            set: { if !$0 { model.pasteError = nil } }
        )
    }

    private var pasteErrorMessage: String {
        model.pasteError ?? ""
    }

    private func paste(_ items: [PastedItem]) async {
        // A field being typed in doesn't take outside changes until its
        // keyboard goes, and would write its old text back over the paste
        // as it went. Finish the typing first.
        #if canImport(UIKit)
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        #endif
        await model.paste(items)
    }

    @ViewBuilder
    private var savedToast: some View {
        if showSavedConfirmation {
            VStack {
                Spacer()
                Button { savedToastTask?.cancel() } label: {
                    Text("Saved")
                        .amgiFont(.bodyEmphasis)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .amgiMaterial(.light, in: Capsule())
                }
                .buttonStyle(.pressScale)
                .accessibilityHint("Dismisses this message")
                .padding(.bottom, 32)
            }
            .transition(AmgiMotion.slide(from: .bottom))
        }
    }
}

// MARK: - NoteEditorContent

/// The Edit Note form: the note-type's fields and a tags field. Bound to a
/// `NoteEditorModel`; owns no I/O, so it renders in a `#Preview` from a
/// seeded model.
struct NoteEditorContent: View {
    @Environment(\.palette) private var palette
    @Bindable var model: NoteEditorModel
    #if canImport(UIKit)
    @State private var openedPicture: NotePicture?
    @State private var pictureDone = PictureDone()
    #endif

    var body: some View {
        ScrollViewReader { proxy in
            Form {
                #if canImport(UIKit)
                // First, so an old card's pictures are a tap away: to copy,
                // share or save.
                let pictures = model.pictures
                if !pictures.isEmpty {
                    NotePicturesSection(pictures: pictures, opened: $openedPicture, done: pictureDone)
                }
                #endif
                Section {
                    ForEach(Array(model.fieldNames.enumerated()), id: \.element) { index, name in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(name)
                                    .amgiFont(.caption)
                                    .foregroundStyle(palette.textSecondary)
                                // A tag, rather than a line under each such
                                // field saying it's shown as HTML.
                                if !FieldText.isPlain(model[fieldAt: index]) {
                                    Text(verbatim: "HTML")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(palette.textTertiary)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(palette.textTertiary.opacity(0.15), in: Capsule())
                                        .accessibilityLabel("Edited as HTML, so its formatting is kept")
                                }
                            }
                            RichNoteFieldEditor(htmlText: $model[fieldAt: index], clozeTools: model.isClozeField(index))
                                // Rebuilt after a paste: an editor settles
                                // on plain text or HTML once, as it opens.
                                .id(model.pasteCount)
                            if model.isClozeField(index) {
                                ClozeFieldSummary(html: model[fieldAt: index])
                            }
                        }
                        .id(name)
                    }
                }

                Section {
                    TagsRow(tags: $model.tags)
                }
            }
            #if canImport(UIKit)
            .overlay(alignment: .top) { PictureDoneBanner(done: pictureDone) }
            .sheet(item: $openedPicture) { picture in
                PictureViewer(picture: picture)
            }
            #endif
            .onChange(of: model.pasteCount) { _, _ in
                // Bring the end of the field that was pasted into on screen,
                // once the rebuilt editor has taken its new height.
                guard let name = model.pasteTargetName else { return }
                Task {
                    try? await Task.sleep(for: .milliseconds(150))
                    withAnimation(AmgiMotion.standard) { proxy.scrollTo(name, anchor: .bottom) }
                }
            }
        }
    }
}

// MARK: - Pictures

/// A picture in a note: the media file one of its fields shows.
struct NotePicture: Identifiable, Hashable {
    let filename: String
    /// The field it's in, "Extra" say.
    let fieldName: String
    let url: URL

    var id: String { "\(fieldName)/\(filename)" }
}

#if canImport(UIKit)
/// The note's pictures, one row each (a row's long-press menu is only its
/// own as a row of its own). A tap opens one full size; the ⋯ button or a
/// long press copies, shares or saves it without opening it.
struct NotePicturesSection: View {
    let pictures: [NotePicture]
    @Binding var opened: NotePicture?
    let done: PictureDone

    @Environment(\.palette) private var palette

    var body: some View {
        Section {
            ForEach(pictures) { picture in
                HStack(spacing: 12) {
                    Button { opened = picture } label: {
                        HStack(spacing: 12) {
                            PictureThumbnail(url: picture.url, side: 64)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(picture.fieldName)
                                    .amgiFont(.bodyEmphasis)
                                    .foregroundStyle(palette.textPrimary)
                                Text(picture.filename)
                                    .amgiFont(.micro)
                                    .foregroundStyle(palette.textSecondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Picture in \(picture.fieldName)")
                    .accessibilityHint("Opens it, to copy, share or save")
                    Menu {
                        PictureActions(picture: picture, done: done)
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.system(size: 22))
                            .frame(width: 36, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Copy, share or save")
                }
                .contextMenu {
                    PictureActions(picture: picture, done: done)
                } preview: {
                    PictureFullSize(url: picture.url)
                        .frame(minWidth: 240, minHeight: 240)
                }
            }
        } header: {
            HStack {
                Text(pictures.count == 1 ? "Picture" : "Pictures (\(pictures.count))")
                Spacer()
                if pictures.count > 1 {
                    ShareLink(items: pictures.map(\.url)) {
                        Label("Share All", systemImage: "square.and.arrow.up")
                            .labelStyle(.titleAndIcon)
                    }
                    .textCase(nil)
                }
            }
        } footer: {
            Text("Tap a picture to open it. Copy, share or save it from ⋯.")
        }
    }
}

/// Copy, Share and Save to Photos for one picture, for a menu.
struct PictureActions: View {
    let picture: NotePicture
    let done: PictureDone

    var body: some View {
        Button("Copy", systemImage: "doc.on.doc") {
            done.show(PictureFile.copy(picture.url) ? "Copied" : "Couldn’t copy the picture")
        }
        ShareLink(item: picture.url) {
            Label("Share…", systemImage: "square.and.arrow.up")
        }
        Button("Save to Photos", systemImage: "photo.badge.arrow.down") {
            done.show(PictureFile.saveToPhotos(picture.url) ? "Saved to Photos" : "Couldn’t save the picture")
        }
    }
}

/// One picture full size, to zoom into, with Copy, Share and Save to
/// Photos along the bottom.
struct PictureViewer: View {
    let picture: NotePicture

    @Environment(\.dismiss) private var dismiss
    @State private var zoom: CGFloat = 1
    @State private var steadyZoom: CGFloat = 1
    @State private var done = PictureDone()

    var body: some View {
        NavigationStack {
            ScrollView([.horizontal, .vertical]) {
                PictureFullSize(url: picture.url)
                    .scaleEffect(zoom)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding()
            }
            .gesture(
                MagnifyGesture()
                    .onChanged { zoom = max(1, min(steadyZoom * $0.magnification, 6)) }
                    .onEnded { _ in steadyZoom = zoom }
            )
            .onTapGesture(count: 2) {
                withAnimation { zoom = zoom > 1 ? 1 : 2.5 }
                steadyZoom = zoom
            }
            .overlay(alignment: .top) { PictureDoneBanner(done: done) }
            .navigationTitle(picture.fieldName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItemGroup(placement: .bottomBar) {
                    Button("Copy", systemImage: "doc.on.doc") {
                        done.show(PictureFile.copy(picture.url) ? "Copied" : "Couldn’t copy the picture")
                    }
                    .labelStyle(.titleAndIcon)
                    Spacer()
                    ShareLink(item: picture.url) {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                    .labelStyle(.titleAndIcon)
                    Spacer()
                    Button("Save", systemImage: "photo.badge.arrow.down") {
                        done.show(PictureFile.saveToPhotos(picture.url) ? "Saved to Photos" : "Couldn’t save the picture")
                    }
                    .labelStyle(.titleAndIcon)
                }
            }
        }
    }
}

/// A short "Copied" or "Saved to Photos" at the top, gone after a moment.
@MainActor
@Observable
final class PictureDone {
    private(set) var message: String?
    @ObservationIgnored private var hide: Task<Void, Never>?

    func show(_ text: String) {
        message = text
        hide?.cancel()
        hide = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.6))
            guard !Task.isCancelled else { return }
            self?.message = nil
        }
    }
}

struct PictureDoneBanner: View {
    let done: PictureDone

    var body: some View {
        if let message = done.message {
            Text(message)
                .amgiFont(.bodyEmphasis)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .amgiMaterial(.light, in: Capsule())
                .padding(.top, 8)
                .transition(.opacity)
                .sensoryFeedback(.success, trigger: message)
        }
    }
}

/// Copying and saving a picture file.
@MainActor
enum PictureFile {
    /// Puts the file on the clipboard as itself (a GIF stays a GIF), and as
    /// an image, which every app can paste.
    static func copy(_ url: URL) -> Bool {
        guard let data = try? Data(contentsOf: url), let image = UIImage(data: data) else { return false }
        var item: [String: Any] = [UTType.png.identifier: image.pngData() ?? data]
        if let type = UTType(filenameExtension: url.pathExtension), type.conforms(to: .image) {
            item[type.identifier] = data
        }
        UIPasteboard.general.items = [item]
        return true
    }

    static func saveToPhotos(_ url: URL) -> Bool {
        guard let image = UIImage(contentsOfFile: url.path) else { return false }
        UIImageWriteToSavedPhotosAlbum(image, nil, nil, nil)
        return true
    }
}

/// Reading picture files, off the main thread.
enum PictureLoading {
    /// The picture made small enough for a thumbnail.
    @concurrent static func thumbnail(of url: URL, side: CGFloat) async -> UIImage? {
        guard let image = UIImage(contentsOfFile: url.path) else { return nil }
        let scale = 3.0
        let small = await image.byPreparingThumbnail(ofSize: CGSize(width: side * scale, height: side * scale))
        return small ?? image
    }

    @concurrent static func fullSize(of url: URL) async -> UIImage? {
        await UIImage(contentsOfFile: url.path)?.byPreparingForDisplay()
    }
}

/// A square thumbnail of a picture file, loaded off the main thread.
struct PictureThumbnail: View {
    let url: URL
    let side: CGFloat

    @Environment(\.palette) private var palette
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(palette.surface)
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "photo")
                    .foregroundStyle(palette.textTertiary)
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .task(id: url) { image = await PictureLoading.thumbnail(of: url, side: side) }
    }
}

/// A picture at full size, fitted to the space it's given.
struct PictureFullSize: View {
    let url: URL

    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                ProgressView()
            }
        }
        .task(id: url) { image = await PictureLoading.fullSize(of: url) }
    }
}
#endif

// MARK: - Preview

#if DEBUG
#Preview {
    let model = NoteEditorModel(note: NoteRecord(
        id: NoteID(1), guid: "g1", mid: NotetypeID(1), mod: 0, flds: "", sfld: "", csum: 0
    ))
    model.fieldNames = ["Front", "Back"]
    model.fieldValues = ["안녕하세요", "Hello"]
    model.tags = "vocab korean"
    return NavigationStack {
        NoteEditorContent(model: model)
            .navigationTitle("Edit Note")
            .navigationBarTitleDisplayMode(.inline)
    }
}
#endif
