import SwiftUI

struct ClipboardView: View {
    @ObservedObject var history: ClipboardHistory
    let appearance: LauncherAppearance
    let back: () -> Void
    let close: () -> Void
    var install: (((UInt16) -> Bool)?) -> Void = { _ in }
    @State private var query = ""
    @State private var scope = ClipboardStore.Scope.all
    @State private var selected = 0
    @State private var copied: String?
    @State private var reset: Task<Void, Never>?
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced

    private func reload() {
        selected = 0
        focused = true
        history.load(query: query, scope: scope)
    }
    private func copy(_ item: ClipboardHistory.Item, dismiss: Bool = false) {
        reset?.cancel()
        history.copy(item) {
            reset?.cancel()
            copied = item.id
            NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                userInfo: [.announcement: NSLocalizedString("Copied", comment: ""), .priority: NSAccessibilityPriorityLevel.high.rawValue])
            reset = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(dismiss ? 180 : 1200))
                guard !Task.isCancelled else { return }
                copied = nil
                if dismiss { close() }
            }
        }
    }
    private func key(_ code: UInt16) -> Bool {
        switch code {
        case 53:
            if query.isEmpty { back() } else { query = "" }
        case 125:
            if selected + 1 < history.items.count { selected += 1 }
            if selected + 5 >= history.items.count && history.hasMore { more() }
        case 126: selected = max(0, selected - 1)
        case 8, 36, 76:
            if history.items.indices.contains(selected) { copy(history.items[selected], dismiss: code != 8) }
        default: return false
        }
        return true
    }
    private func more() { history.load(more: true, query: query, scope: scope) }
    var body: some View {
        VStack(spacing: 0) {
            LauncherHeader(appearance: appearance, showSearchIcon: false) {
                Button(action: back) { Image(systemName: "chevron.left").frame(width: 24, height: 36) }
                    .buttonStyle(.plain).accessibilityLabel(Text("Back to search"))
                Image(systemName: "magnifyingglass").font(.body).opacity(0.65)
                TextField("", text: $query).textFieldStyle(.plain).focused($focused)
                    .accessibilityLabel(Text("Search clipboard"))
                    .overlay(alignment: .leading) {
                        if query.isEmpty {
                            Text("Search clipboard").font(appearance.placeholderFont)
                                .foregroundColor(appearance.placeholderColor).allowsHitTesting(false)
                        }
                    }
                    .accessibilityIdentifier("clipboard.search")
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill").font(.body) }
                        .buttonStyle(.plain).accessibilityLabel(Text("Clear search"))
                }
                Picker("Clipboard History", selection: $scope) {
                    Text("All").tag(ClipboardStore.Scope.all)
                    Image(systemName: "text.alignleft").accessibilityLabel(Text("Text")).tag(ClipboardStore.Scope.text)
                    Image(systemName: "photo").accessibilityLabel(Text("Image")).tag(ClipboardStore.Scope.images)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 126).font(.body)
                    .environment(\.colorScheme, appearance.xp || appearance.dark ? .dark : .light)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        if !history.recording {
                            Text("Clipboard recording is off. Enable it in Settings.").font(.caption).padding(4)
                        }
                        if let error = history.error {
                            HStack {
                                Text(error).foregroundStyle(.red)
                                Button { history.error = nil } label: { Image(systemName: "xmark") }
                                    .accessibilityLabel(Text("Close"))
                            }
                        }
                        if history.items.isEmpty && !history.loading {
                            ContentUnavailableView(query.isEmpty ? "No clipboard history" : "No matches",
                                                   systemImage: query.isEmpty ? "clipboard" : "magnifyingglass")
                                .frame(height: 225)
                        }
                        ForEach(Array(history.items.enumerated()), id: \.element.id) { index, item in
                            ClipboardRow(history: history, item: item, appearance: appearance,
                                         selected: selected == index, copied: copied == item.id,
                                         select: { selected = index; focused = true },
                                         copy: { dismiss in selected = index; copy(item, dismiss: dismiss) })
                                .id(item.id)
                        }
                        if history.loading { ProgressView().controlSize(.small).padding() }
                        else if history.hasMore { Button("Load more", action: more).padding(8) }
                    }.padding(8)
                }.onChange(of: selected) { _, index in
                    if history.items.indices.contains(index) { proxy.scrollTo(history.items[index].id) }
                }
            }
            Divider()
            HStack {
                if copied != nil { Label("Copied", systemImage: "checkmark.circle.fill").foregroundStyle(appearance.accent) }
                else { Label("Clipboard History", systemImage: "clipboard") }
                Spacer()
                Text("↑↓   ⌘C Copy   ↵ Copy & close")
            }.font(.caption.weight(.medium)).padding(.horizontal, 18).frame(height: 32)
                .animation(reduced ? nil : LauncherMotion.transition, value: copied)
        }
        .onAppear { install(key); reload(); DispatchQueue.main.async { focused = true } }
        .onDisappear { install(nil); reset?.cancel() }
        .onChange(of: query) { reload() }
        .onChange(of: scope) { reload() }
    }
}

private struct ClipboardRow: View {
    let history: ClipboardHistory
    let item: ClipboardHistory.Item
    let appearance: LauncherAppearance
    let selected: Bool
    let copied: Bool
    let select: () -> Void
    let copy: (Bool) -> Void
    @State private var hovered = false
    @State private var thumbnail: ClipboardHistory.Thumbnail?
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let thumbnail {
                    Image(decorative: thumbnail.image, scale: 2).resizable().scaledToFit()
                } else {
                    Image(systemName: item.isImage ? "photo" : "text.alignleft").foregroundStyle(appearance.accent)
                }
            }.frame(width: 40, height: 38).background(appearance.foreground.opacity(0.05))
                .clipShape(RoundedRectangle(cornerRadius: 7))
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: thumbnail?.description ?? item.preview).font(appearance.rowFont).lineLimit(1).truncationMode(.tail)
                if let stamp = ClipboardStore.timestamp(item.id) {
                    Text(Date(timeIntervalSince1970: Double(stamp) / 1e6), format: .dateTime.month(.abbreviated).day().hour().minute().second())
                        .font(.caption.monospacedDigit()).opacity(0.72)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            Button { copy(false) } label: {
                Image(systemName: copied ? "checkmark.circle.fill" : "doc.on.doc")
                    .contentTransition(reduced ? .identity : .symbolEffect(.replace))
                    .foregroundStyle(copied ? appearance.accent : appearance.foreground)
                    .frame(width: 40, height: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).help("Copy").accessibilityLabel(Text("Copy"))
                .opacity(copied || hovered || selected ? 1 : 0.45)
        }
        .padding(.leading, 10).padding(.trailing, 4).frame(height: 56)
        .background(selected ? appearance.selection : hovered ? appearance.foreground.opacity(0.05) : .clear)
        .clipShape(RoundedRectangle(cornerRadius: appearance.rowCornerRadius))
        .contentShape(Rectangle())
        .help(item.isImage ? item.id : item.preview)
        .onHover { hovered = $0 }
        .animation(reduced ? nil : LauncherMotion.transition, value: selected)
        .onTapGesture(count: 2) { copy(true) }
        .simultaneousGesture(TapGesture().onEnded { select() })
        .contextMenu { Button("Copy", systemImage: "doc.on.doc") { copy(false) } }
        .accessibilityAction(named: Text("Copy")) { copy(false) }
        .task(id: item.id) { if item.isImage { thumbnail = await history.thumbnail(item) } }
    }
}
