import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// One picture the user added, already shrunk to a JPEG for the wire, and where it came from.
struct AttachedPicture: Identifiable, Equatable {
  let id = UUID()
  let jpeg: Data
  /// "photos", "camera", "pdf", "file" or "shared".
  let from: String
}

/// What the user has added so far, and which picker is open. Owned by the sheet, so the pickers are
/// presented from its root (a picker presented from deep inside a scrolling sheet does not open).
@Observable
final class PictureAttachState {
  var attached: [AttachedPicture] = []
  var libraryShown = false
  var cameraShown = false
  var filesShown = false
  var picked: [PhotosPickerItem] = []
  var working = false
  /// A plain line about the last thing added ("Only the first 6 pages are sent.").
  var note: String?
  var viewing: Int?

  var room: Int { DescribePictures.maxCount - attached.count }

  func addPhotos(_ items: [PhotosPickerItem]) async {
    var files: [(Data, String)] = []
    for item in items {
      if let data = try? await item.loadTransferable(type: Data.self) { files.append((data, "photos")) }
    }
    await add(files)
  }

  /// Shrinks each file (or each PDF page) away from the screen, then adds as many as there is room for.
  func add(_ files: [(Data, String)]) async {
    guard !files.isEmpty else { return }
    working = true
    defer { working = false }
    let room = self.room
    let made = await Task.detached { () -> (pictures: [(Data, String)], note: String?) in
      var out: [(Data, String)] = []
      var note: String?
      for (data, from) in files {
        if DescribePictures.isPDF(data) {
          do throws(DescribePictures.Problem) {
            let (pages, total) = try DescribePictures.pdf(data)
            out += pages.map { ($0, "pdf") }
            if total > DescribePictures.maxCount { note = "Only the first \(DescribePictures.maxCount) pages are sent; this PDF has \(total)." }
          } catch { note = error.message }
        } else {
          do throws(DescribePictures.Problem) { out.append((try DescribePictures.jpeg(data), from)) } catch { note = error.message }
        }
      }
      if out.count > room {
        out = Array(out.prefix(room))
        note = note ?? "Only \(DescribePictures.maxCount) pictures can go; the rest were left out."
      }
      return (out, note)
    }.value
    attached += made.pictures.map { AttachedPicture(jpeg: $0.0, from: $0.1) }
    note = made.note
  }

  /// Files chosen in Files (pictures or PDFs).
  func addFiles(_ urls: [URL]) async {
    let files = urls.compactMap { url -> Data? in
      let opened = url.startAccessingSecurityScopedResource()
      defer { if opened { url.stopAccessingSecurityScopedResource() } }
      return try? Data(contentsOf: url)
    }
    await add(files.map { ($0, DescribePictures.isPDF($0) ? "pdf" : "file") })
  }

  #if targetEnvironment(simulator)
  /// Simulator only: `-NavFitInjectPicture <path>[,<path>...]` adds pictures or a PDF from the Mac's disk
  /// when the sheet opens, so a test or a screenshot needs no system picker.
  func injectForSimulator() async {
    guard attached.isEmpty, let paths = UserDefaults.standard.string(forKey: "NavFitInjectPicture") else { return }
    let files = paths.split(separator: ",").compactMap { try? Data(contentsOf: URL(fileURLWithPath: String($0))) }
    await add(files.map { ($0, DescribePictures.isPDF($0) ? "pdf" : "photos") })
  }
  #endif
}

extension View {
  /// The photo library, the camera, Files and the full-size viewer for "Add a picture or PDF",
  /// presented from the view this is applied to (the sheet's root).
  func pictureSources(_ state: PictureAttachState) -> some View {
    @Bindable var state = state
    return self
      .photosPicker(isPresented: $state.libraryShown, selection: $state.picked, maxSelectionCount: max(1, state.room), matching: .images)
      .onChange(of: state.picked) { _, items in
        guard !items.isEmpty else { return }
        state.picked = []
        Task { await state.addPhotos(items) }
      }
      .fullScreenCover(isPresented: $state.cameraShown) {
        CameraPicker { image in
          guard let data = image?.jpegData(compressionQuality: 0.95) else { return }
          Task { await state.add([(data, "camera")]) }
        }
        .ignoresSafeArea()
      }
      .fileImporter(isPresented: $state.filesShown, allowedContentTypes: [.pdf, .image], allowsMultipleSelection: true) { result in
        guard case .success(let urls) = result else { return }
        Task { await state.addFiles(urls) }
      }
      .fullScreenCover(item: Binding(get: { state.viewing.map { ViewerTarget(index: $0) } }, set: { state.viewing = $0?.index })) { target in
        PictureViewer(pictures: state.attached.map(\.jpeg), start: target.index)
      }
  }
}

/// "Add a picture or PDF": the photo library (several at once), the camera, or Files (PDFs and
/// pictures). Each picture is shrunk on the way in; a PDF gives one picture a page, the first 6.
/// Thumbnails, each removable, and a count ("3 of 6").
struct PictureAttach: View {
  var state: PictureAttachState

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 10) {
        Menu {
          Button { state.libraryShown = true } label: { Label("Photo library", systemImage: "photo.on.rectangle") }
            .accessibilityIdentifier("attach.photos")
          Button { state.cameraShown = true } label: { Label("Camera", systemImage: "camera") }
            .disabled(!UIImagePickerController.isSourceTypeAvailable(.camera))
            .accessibilityIdentifier("attach.camera")
          Button { state.filesShown = true } label: { Label("Files", systemImage: "folder") }
            .accessibilityIdentifier("attach.files")
        } label: {
          HStack(spacing: 8) {
            Image(systemName: "photo.badge.plus").font(.system(size: 16, weight: .semibold))
            Text("Add a picture or PDF").font(.subheadline.weight(.semibold))
          }
          .foregroundStyle(state.room > 0 ? Palette.ink : Palette.quiet)
          .padding(.horizontal, 14).frame(height: 44)
          .background(Capsule().fill(Palette.card))
          .overlay(Capsule().strokeBorder(Palette.ink.opacity(0.12)))
        }
        .disabled(state.room <= 0 || state.working)
        .accessibilityIdentifier("attach.menu")
        if state.working { ProgressView() }
        Spacer()
        if !state.attached.isEmpty {
          Text("\(state.attached.count) of \(DescribePictures.maxCount)").font(.footnote.weight(.semibold)).monospacedDigit().foregroundStyle(Palette.quiet)
            .accessibilityIdentifier("attach.count")
        }
      }
      Text("A screenshot from another app, a photo of your notes, or a PDF.")
        .font(.footnote).foregroundStyle(Palette.quiet).fixedSize(horizontal: false, vertical: true)
      if !state.attached.isEmpty {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 12) {
            ForEach(Array(state.attached.enumerated()), id: \.element.id) { i, p in thumbnail(p, index: i) }
          }
          .padding(.vertical, 8).padding(.trailing, 8)
        }
      }
      if let note = state.note {
        Text(note).font(.footnote.weight(.medium)).foregroundStyle(Palette.gold).fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier("attach.note")
      }
    }
    #if targetEnvironment(simulator)
    .task { await state.injectForSimulator() }
    #endif
  }

  private func thumbnail(_ p: AttachedPicture, index: Int) -> some View {
    ZStack(alignment: .topTrailing) {
      Button { state.viewing = index } label: {
        PictureThumb(data: p.jpeg, size: 76)
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Picture \(index + 1)")
      .accessibilityIdentifier("attach.thumb.\(index)")
      Button { state.attached.removeAll { $0.id == p.id }; state.note = nil } label: {
        Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
          .frame(width: 22, height: 22).background(Circle().fill(Color.black.opacity(0.7)))
          .overlay(Circle().strokeBorder(Color.white.opacity(0.5)))
      }
      .buttonStyle(.plain)
      .offset(x: 6, y: -6)
      .accessibilityLabel("Remove picture \(index + 1)")
      .accessibilityIdentifier("attach.remove.\(index)")
    }
  }
}

struct ViewerTarget: Identifiable { var index: Int; var id: Int { index } }

/// A square thumbnail of a JPEG.
struct PictureThumb: View {
  let data: Data
  var size: CGFloat = 76

  var body: some View {
    Group {
      if let image = UIImage(data: data) {
        Image(uiImage: image).resizable().scaledToFill()
      } else {
        Palette.well
      }
    }
    .frame(width: size, height: size)
    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.ink.opacity(0.12)))
  }
}

/// The pictures full size, one at a time: swipe between them, pinch to look closer.
struct PictureViewer: View {
  let pictures: [Data]
  var start = 0
  @State private var page = 0
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    ZStack(alignment: .topTrailing) {
      Color.black.ignoresSafeArea()
      TabView(selection: $page) {
        ForEach(Array(pictures.enumerated()), id: \.offset) { i, data in
          ZoomablePicture(data: data).tag(i)
        }
      }
      .tabViewStyle(.page(indexDisplayMode: pictures.count > 1 ? .always : .never))
      HStack(spacing: 12) {
        if pictures.count > 1 {
          Text("\(page + 1) of \(pictures.count)").font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(.white.opacity(0.85))
        }
        Button { dismiss() } label: {
          Image(systemName: "xmark").font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
            .frame(width: 40, height: 40).background(Circle().fill(Color.white.opacity(0.18)))
        }
        .accessibilityLabel("Close")
        .accessibilityIdentifier("viewer.close")
      }
      .padding(.horizontal, 16).padding(.top, 8)
    }
    .onAppear { page = start }
  }
}

private struct ZoomablePicture: View {
  let data: Data
  @State private var scale: CGFloat = 1
  @State private var settled: CGFloat = 1

  var body: some View {
    Group {
      if let image = UIImage(data: data) {
        Image(uiImage: image).resizable().scaledToFit()
      } else {
        Text("This picture cannot be shown.").foregroundStyle(.white)
      }
    }
    .scaleEffect(scale)
    .gesture(MagnifyGesture()
      .onChanged { scale = min(5, max(1, settled * $0.magnification)) }
      .onEnded { _ in settled = scale })
    .onTapGesture(count: 2) { withAnimation { scale = scale > 1 ? 1 : 2.5; settled = scale } }
  }
}

/// The review's strip: the user's pictures above NavFit's answer, each opening full size; or a line when they
/// were added on the other phone, which keeps the only copy.
struct PictureStrip: View {
  let strip: DescribePictures.Strip
  let pictures: [Data]
  /// Opens picture n full size; the screen that holds the strip presents the viewer.
  let open: (Int) -> Void

  var body: some View {
    if let line = strip.line {
      VStack(alignment: .leading, spacing: 8) {
        HStack(spacing: 6) {
          Image(systemName: "photo.on.rectangle").font(.system(size: 13, weight: .semibold))
          Text(line).font(.footnote.weight(.semibold))
        }
        .foregroundStyle(Palette.quiet)
        if case .local = strip {
          ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
              ForEach(Array(pictures.enumerated()), id: \.offset) { i, data in
                Button { open(i) } label: { PictureThumb(data: data, size: 96) }
                  .buttonStyle(.plain)
                  .accessibilityLabel("Picture \(i + 1), open full size")
                  .accessibilityIdentifier("review.picture.\(i)")
              }
            }
          }
          Text("Check the numbers against your pictures: NavFit read them, and nothing else checks the weights.")
            .font(.caption).foregroundStyle(Palette.quiet).fixedSize(horizontal: false, vertical: true)
        }
      }
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("review.pictures")
    }
  }
}
