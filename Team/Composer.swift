import SwiftUI
import UniformTypeIdentifiers

struct Draft {
  var content = NSAttributedString()
  var files: [LocalFile] = []
  var reused = Set<UUID>()
  var selection = NSRange(location: 0, length: 0)

  // Keep the wire format readable for clients without a rich editor.
  var markdown: String {
    var result = ""
    content.enumerateAttributes(in: NSRange(location: 0, length: content.length)) {
      attributes, range, _ in
      let text = (content.string as NSString).substring(with: range)
      let traits = (attributes[.font] as? UIFont)?.fontDescriptor.symbolicTraits ?? []
      var marker = ""
      if attributes[.strikethroughStyle] as? Int == 1 { marker += "~~" }
      if traits.contains(.traitBold) { marker += "**" }
      if traits.contains(.traitItalic) { marker += "*" }
      if traits.contains(.traitMonoSpace) { marker += "`" }
      if marker.isEmpty {
        result += text
        return
      }
      result += text.components(separatedBy: "\n").map { line in
        guard let start = line.firstIndex(where: { !$0.isWhitespace }),
          let end = line.lastIndex(where: { !$0.isWhitespace })
        else { return line }
        return String(line[..<start]) + marker + String(line[start...end])
          + String(marker.reversed()) + String(line[line.index(after: end)...])
      }.joined(separator: "\n")
    }
    return result
  }

  static func display(_ value: String) -> AttributedString {
    var formatted =
      (try? AttributedString(
        markdown: value,
        options: .init(
          interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(value)
    formatted.link = nil
    return formatted
  }
}

private enum Style: String, CaseIterable {
  case bold, italic, strikethrough, code
  var image: String { self == .code ? "chevron.left.forwardslash.chevron.right" : rawValue }
  func toggled(_ attributes: [NSAttributedString.Key: Any]) -> [NSAttributedString.Key: Any] {
    var value = attributes
    if self == .strikethrough {
      value[.strikethroughStyle] = attributes[.strikethroughStyle] as? Int == 1 ? 0 : 1
    } else {
      let font = attributes[.font] as? UIFont ?? .preferredFont(forTextStyle: .body)
      var traits = font.fontDescriptor.symbolicTraits.intersection([
        .traitBold, .traitItalic, .traitMonoSpace,
      ])
      let trait: UIFontDescriptor.SymbolicTraits =
        self == .bold ? .traitBold : self == .italic ? .traitItalic : .traitMonoSpace
      traits.formSymmetricDifference(trait)
      let base: UIFont =
        traits.contains(.traitMonoSpace)
        ? .monospacedSystemFont(ofSize: font.pointSize, weight: .regular)
        : .systemFont(ofSize: font.pointSize)
      let descriptor = base.fontDescriptor.withSymbolicTraits(traits) ?? base.fontDescriptor
      value[.font] = UIFont(descriptor: descriptor, size: font.pointSize)
    }
    return value
  }
}

@MainActor private final class EditorHandle {
  weak var view: UITextView?
  func apply(_ style: Style) {
    guard let view else { return }
    let selection = view.selectedRange
    if selection.length == 0 {
      view.typingAttributes = style.toggled(view.typingAttributes)
    } else {
      let updated = NSMutableAttributedString(attributedString: view.attributedText)
      view.attributedText.enumerateAttributes(in: selection) { attributes, range, _ in
        updated.setAttributes(style.toggled(attributes), range: range)
      }
      view.attributedText = updated
      view.selectedRange = selection
      view.delegate?.textViewDidChange?(view)
    }
  }
}

private struct DraftEditor: UIViewRepresentable {
  @Binding var draft: Draft
  @Binding var focused: Bool
  let handle: EditorHandle
  let placeholder: String
  let full: Bool

  func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
    guard !full, let width = proposal.width, width > 0 else { return nil }
    let measured = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
    let line = UIFont.preferredFont(forTextStyle: .body).lineHeight
    let limit = focused ? ceil(5 * line + 20) : max(44, ceil(line + 20))
    return CGSize(width: width, height: min(limit, max(44, ceil(measured.height))))
  }

  func makeCoordinator() -> Coordinator { Coordinator(self) }
  func makeUIView(context: Context) -> UITextView {
    let view = UITextView()
    handle.view = view
    view.backgroundColor = .clear
    view.font = .preferredFont(forTextStyle: .body)
    view.textColor = UIColor(Color.ink)
    view.textContainerInset = UIEdgeInsets(top: 10, left: 0, bottom: 10, right: 0)
    view.textContainer.lineFragmentPadding = 0
    view.adjustsFontForContentSizeCategory = true
    view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    view.setContentHuggingPriority(.defaultLow, for: .horizontal)
    view.accessibilityLabel = placeholder
    view.delegate = context.coordinator
    return view
  }
  func updateUIView(_ view: UITextView, context: Context) {
    context.coordinator.parent = self
    if !view.attributedText.isEqual(to: draft.content), view.markedTextRange == nil {
      view.attributedText = draft.content
      view.selectedRange = draft.selection
    }
    if draft.content.length == 0, view.font == nil || !focused {
      view.font = .preferredFont(forTextStyle: .body)
      view.textColor = UIColor(Color.ink)
    }
  }
  final class Coordinator: NSObject, UITextViewDelegate {
    var parent: DraftEditor
    init(_ parent: DraftEditor) { self.parent = parent }
    func textViewDidBeginEditing(_ view: UITextView) { parent.focused = true }
    func textViewDidEndEditing(_ view: UITextView) { parent.focused = false }
    func textViewDidChange(_ view: UITextView) {
      parent.draft.content = NSAttributedString(attributedString: view.attributedText)
      parent.draft.selection = view.selectedRange
    }
    func textViewDidChangeSelection(_ view: UITextView) {
      if view.isFirstResponder && view.selectedRange != parent.draft.selection {
        parent.draft.selection = view.selectedRange
      }
    }
  }
}

// A non-cancelling recognizer lets the tapped control still receive the first tap.
private struct TapAway: UIViewRepresentable {
  let handle: EditorHandle
  final class Area: UIView, UIGestureRecognizerDelegate {
    var handle: EditorHandle?
    lazy var tap = UITapGestureRecognizer(target: self, action: #selector(close))
    override func didMoveToWindow() {
      super.didMoveToWindow()
      tap.view?.removeGestureRecognizer(tap)
      tap.cancelsTouchesInView = false
      tap.delegate = self
      window?.addGestureRecognizer(tap)
    }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch)
      -> Bool
    {
      handle?.view?.isFirstResponder == true && !bounds.contains(touch.location(in: self))
    }
    func gestureRecognizer(
      _ gestureRecognizer: UIGestureRecognizer,
      shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool { true }
    @objc func close() { handle?.view?.resignFirstResponder() }
  }
  func makeUIView(context: Context) -> Area {
    let area = Area()
    area.isUserInteractionEnabled = false
    area.handle = handle
    return area
  }
  func updateUIView(_ uiView: Area, context: Context) {}
}

struct Composer: View {
  @Binding var draft: Draft
  let placeholder: String
  var busy = false
  var agent = false
  var send: (String, [LocalFile]) -> Bool
  @State private var full = false
  @Environment(\.hasActionRail) private var rail

  var body: some View {
    WritingPad(
      draft: $draft, placeholder: placeholder, busy: busy, agent: agent,
      full: false, resize: { full = true }, send: send
    )
    .glass(RoundedRectangle(cornerRadius: 25))
    .padding(.leading, rail ? 19 : 14)
    .padding(.trailing, rail ? 9 : 14)
    .padding(.top, 8).padding(.bottom, rail ? -10 : 8)
    .fullScreenCover(isPresented: $full) {
      WritingPad(
        draft: $draft, placeholder: placeholder, busy: busy, agent: agent,
        full: true, resize: { full = false }, send: send
      )
      .padding(Geometry.gutter).background { Paper() }
    }
  }
}

private struct WritingPad: View {
  @EnvironmentObject var store: Workspace
  @Binding var draft: Draft
  let placeholder: String
  let busy, agent, full: Bool
  let resize: () -> Void
  let send: (String, [LocalFile]) -> Bool
  @State private var handle = EditorHandle()
  @State private var focused = false
  @State private var importing = false
  @State private var loading = false
  @State private var confirm = false
  @State private var problem: String?
  var expanded: Bool { focused || full }
  var message: String? {
    if agent && !draft.files.isEmpty
      && draft.content.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    {
      return "/files"
    }
    return Screen.message(draft.markdown)
  }
  var body: some View {
    VStack(spacing: 0) {
      if full {
        HStack {
          Text(placeholder).font(.headline)
          Spacer()
          sizeButton
        }
      }
      if !draft.files.isEmpty {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack {
            ForEach(draft.files) { file in
              FileChip(file: file) {
                draft.files.removeAll { $0.id == file.id }
                if !draft.reused.contains(file.id) {
                  try? FileManager.default.removeItem(
                    at: file.url(in: LocalFile.folder(owner: store.inbox.me)))
                }
                draft.reused.remove(file.id)
              }
            }
          }.padding(.horizontal, 9)
        }.fixedSize(horizontal: false, vertical: true).padding(.top, 6)
        Text(
          agent
            ? "Local files · Send alone to inspect on this iPhone"
            : "Only on this iPhone · Others receive the text"
        )
        .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 8).padding(.top, 4)
      }
      HStack(spacing: 0) {
        if !expanded { attach }
        DraftEditor(
          draft: $draft, focused: $focused, handle: handle, placeholder: placeholder, full: full
        )
        .frame(minHeight: 44, maxHeight: full ? .infinity : nil)
        .overlay(alignment: .topLeading) {
          if draft.content.length == 0 {
            Text(placeholder).foregroundStyle(.secondary).padding(.top, 10).allowsHitTesting(
              false)
          }
        }.padding(.horizontal, expanded ? 14 : 3)
        if !expanded { submit }
      }
      if expanded {
        HStack(spacing: 0) {
          attach
          ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
              ForEach(Style.allCases, id: \.self) { style in
                Button {
                  handle.apply(style)
                } label: {
                  Image(systemName: style.image).frame(width: 40, height: 44)
                }.accessibilityLabel(style.rawValue.capitalized)
              }
            }
          }.frame(height: 44)
          if !full { sizeButton }
          submit
        }
      }
    }.padding(3).foregroundStyle(Color.ink).background { if !full { TapAway(handle: handle) } }
      .animation(.snappy(duration: 0.2), value: focused)
      .task {
        if full {
          await Task.yield()
          handle.view?.becomeFirstResponder()
        }
      }
      .fileImporter(
        isPresented: $importing, allowedContentTypes: [.data], allowsMultipleSelection: true
      ) { result in
        do {
          let urls = try result.get()
          guard urls.count + draft.files.count <= LocalFile.maxCount else {
            problem = "Attach up to four files at a time."
            return
          }
          let owner = store.inbox.me
          loading = true
          Task {
            defer { loading = false }
            do {
              let files = try await LocalFile.pick(urls, owner: owner)
              if owner == store.inbox.me { draft.files += files }
            } catch { problem = error.localizedDescription }
          }
        } catch { problem = error.localizedDescription }
      }
      .alert(
        "Attachment",
        isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })
      ) {
        Button("OK") { problem = nil }
      } message: {
        Text(problem ?? "")
      }
      .confirmationDialog(
        "Include the selected files in this ChatGPT request?", isPresented: $confirm,
        titleVisibility: .visible
      ) {
        Button("Send files to ChatGPT") { commit() }
        Button("Cancel", role: .cancel) {}
      } message: {
        Text(draft.files.map(\.name).joined(separator: ", "))
      }
  }
  var attach: some View {
    Button {
      importing = true
    } label: {
      Group { if loading { ProgressView() } else { Image(systemName: "paperclip").font(.title3) } }
        .frame(width: 44, height: 44)
    }.accessibilityLabel("Attach local files").disabled(loading)
  }
  var sizeButton: some View {
    Button {
      handle.view?.resignFirstResponder()
      resize()
    } label: {
      Image(
        systemName: full
          ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right"
      )
      .frame(width: 44, height: 44)
    }.accessibilityLabel(full ? "Collapse composer" : "Expand composer")
  }
  var submit: some View {
    let enabled = !busy && !loading && message != nil
    return Button {
      if agent && !draft.files.isEmpty && !Conversation.commands.contains(message ?? "") {
        confirm = true
      } else {
        commit()
      }
    } label: {
      Image(systemName: "arrow.up.circle.fill").font(.system(size: 32))
        .foregroundStyle(enabled ? Color.mirple : Color.secondary.opacity(0.42))
        .frame(width: 44, height: 44)
    }.disabled(!enabled).accessibilityLabel("Send")
  }
  func commit() {
    guard let message else { return }
    if send(message, draft.files) {
      handle.view?.resignFirstResponder()
      if full { resize() }
    } else if full {
      problem = "Message saved as a draft. Close the editor to check the conversation."
    }
  }
}
