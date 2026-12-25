import AppKit
import Carbon
import CoreText
import SwiftUI

enum KeyCode {
    static let keyC: UInt16 = 8
    static let returnKey: UInt16 = 36
    static let backspace: UInt16 = 51
    static let escape: UInt16 = 53
    static let enterKey: UInt16 = 76
    static let left: UInt16 = 123
    static let right: UInt16 = 124
    static let down: UInt16 = 125
    static let up: UInt16 = 126
}

// Dot-matrix search glyph, rendered natively at the control's actual size.
struct NothingSearchIcon: View {
    var body: some View {
        Canvas { context, size in
            let points: [(CGFloat, CGFloat)] = (0..<12).map { index in
                let angle = CGFloat(index) * .pi / 6
                return (8 + cos(angle) * 6, 8 + sin(angle) * 6)
            } + [(13, 13), (15, 15), (17, 17)]
            for (x, y) in points {
                let rect = CGRect(
                    x: x * size.width / 20 - 1,
                    y: y * size.height / 20 - 1,
                    width: 2,
                    height: 2
                )
                context.fill(Path(ellipseIn: rect), with: .color(.primary))
            }
        }
        .frame(width: 20, height: 20)
        .accessibilityHidden(true)
    }
}

// Quiet, static background details; the result list remains the visual focus.
struct ThemeAtmosphere: View {
    let theme: String
    let dark: Bool

    var body: some View {
        Canvas { context, size in
            let ink = dark ? Color.white : Color.black
            if theme == "Nothing" {
                let spacing: CGFloat = 9
                for row in 0..<24 {
                    for column in 0..<20 {
                        let x = size.width - 190 + CGFloat(column) * spacing
                        let y = size.height - 205 + CGFloat(row) * spacing
                        let dx = (x - (size.width - 55)) / 140
                        let dy = (y - (size.height - 30)) / 145
                        let fade = max(0, 1 - sqrt(dx * dx + dy * dy))
                        if fade > 0 {
                            let dot = CGRect(x: x, y: y, width: 2, height: 2)
                            context.fill(Path(ellipseIn: dot), with: .color(ink.opacity(fade * (dark ? 0.22 : 0.09))))
                        }
                    }
                }
            } else if theme == "Cyberpunk 2077" {
                let color = dark ? Color(red: 0.91, green: 0.38, blue: 0.26) : Color(red: 0.55, green: 0.20, blue: 0.14)
                for index in 0..<7 {
                    let offset = CGFloat(index) * 16
                    var path = Path()
                    path.move(to: CGPoint(x: size.width - 210 + offset, y: size.height))
                    path.addLine(to: CGPoint(x: size.width - 100 + offset, y: size.height - 88))
                    path.addLine(to: CGPoint(x: size.width + offset, y: size.height - 88))
                    context.stroke(path, with: .color(color.opacity(dark ? 0.13 : 0.055)), lineWidth: 1)
                }
            } else if theme == "Windows XP" {
                var hill = Path()
                hill.move(to: CGPoint(x: size.width * 0.34, y: size.height))
                hill.addCurve(
                    to: CGPoint(x: size.width, y: size.height - 48),
                    control1: CGPoint(x: size.width * 0.62, y: size.height - 110),
                    control2: CGPoint(x: size.width * 0.78, y: size.height + 28)
                )
                hill.addLine(to: CGPoint(x: size.width, y: size.height))
                hill.closeSubpath()
                context.fill(hill, with: .color(Color.blue.opacity(dark ? 0.12 : 0.055)))
            } else {
                let glow = Gradient(colors: [ink.opacity(dark ? 0.045 : 0.018), .clear])
                context.fill(
                    Path(CGRect(origin: .zero, size: size)),
                    with: .radialGradient(glow, center: CGPoint(x: size.width * 0.88, y: size.height * 0.82), startRadius: 0, endRadius: 160)
                )
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct SearchView: View {
    @ObservedObject var model: Model
    let close: () -> Void
    let setRequestBackspace: ((() -> Bool)?) -> Void
    var setClipboardKey: (((UInt16) -> Bool)?) -> Void = { _ in }
    var setSearchKeyHandler: (((UInt16) -> Bool)?) -> Void = { _ in }

    @FocusState private var focus: Bool
    @State private var clickedID: String?
    @State private var requestCommand: String?
    @State private var showingClipboard = false
    @State private var showingEmptyTrash = false
    @State private var recentIndex: Int?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var appearance: LauncherAppearance {
        LauncherAppearance(theme: model.theme, dark: colorScheme == .dark)
    }

    private func matchText(_ name: String) -> Text {
        let query = model.query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let range = Search.range(query, in: name) else { return Text(name) }
        let before = String(name[..<range.lowerBound])
        let after = String(name[range.upperBound...])
        let match = Text(String(name[range])).underline()
        return Text("\(before)\(match)\(after)")
    }

    private func enterRequest(_ command: String) {
        model.rememberCommand(command)
        recentIndex = nil
        if command == "clip" { showingClipboard = true }
        else if command == "emp" { showingEmptyTrash = true }
        else { requestCommand = command }
        model.query = ""
    }

    private func returnToSearch() {
        requestCommand = nil
        model.query = ""
        focus = false
        DispatchQueue.main.async { focus = true }
    }

    private var typedCommand: String? {
        ["add", "proj", "clip"].first { $0 == model.query.lowercased() }
    }

    var body: some View {
        Group {
            if showingEmptyTrash {
                EmptyTrashView(appearance: appearance, cancel: {
                    showingEmptyTrash = false
                    returnToSearch()
                })
            } else if showingClipboard {
                ClipboardView(
                    history: model.clipboard,
                    appearance: appearance,
                    back: {
                        showingClipboard = false
                        returnToSearch()
                    },
                    close: close,
                    install: setClipboardKey
                )
            } else if let command = requestCommand {
                RequestComposerView(
                    model: model.requests,
                    command: command,
                    appearance: appearance,
                    back: returnToSearch,
                    close: close,
                    setBackspace: setRequestBackspace
                )
            } else {
                searchContent
            }
        }
        .frame(width: LauncherAppearance.width, height: LauncherAppearance.height, alignment: .top)
        .foregroundStyle(appearance.foreground)
        .tint(appearance.accent)
        .background {
            ZStack {
                if appearance.cyber || appearance.nothing || appearance.xp {
                    Rectangle()
                        .fill(.ultraThinMaterial)
                        .overlay(appearance.background.opacity(reduceTransparency ? 1 : 0.82))
                } else {
                    Rectangle()
                        .fill(.clear)
                        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: appearance.cornerRadius))
                }
                ThemeAtmosphere(theme: model.theme, dark: appearance.dark)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: appearance.cornerRadius))
        .overlay {
            if appearance.cyber || appearance.nothing || appearance.xp {
                RoundedRectangle(cornerRadius: appearance.cornerRadius)
                    .strokeBorder(appearance.border, lineWidth: 1)
            }
        }
    }

    private func reuseRecent(_ index: Int) {
        guard model.recentCommands.indices.contains(index) else { return }
        let value = model.recentCommands[index]
        recentIndex = nil
        model.query = value
        focus = true
    }

    private func moveSelection(down: Bool) -> Bool {
        let resultCount = model.matches.count
        guard resultCount > 0 || !model.recentCommands.isEmpty else { return false }
        clickedID = nil
        if recentIndex != nil {
            if down && resultCount > 0 {
                recentIndex = nil
                model.selected = 0
            }
        } else if down {
            model.selected = min(model.selected + 1, max(0, resultCount - 1))
        } else if model.selected > 0 {
            model.selected = max(0, min(model.selected - 1, resultCount - 1))
        } else if !model.recentCommands.isEmpty {
            recentIndex = 0
        }
        return true
    }

    private func searchKey(_ key: UInt16) -> Bool {
        guard requestCommand == nil, !showingClipboard, !showingEmptyTrash else { return false }
        switch key {
        case KeyCode.down:
            return moveSelection(down: true)
        case KeyCode.up:
            return moveSelection(down: false)
        case KeyCode.left:
            guard let index = recentIndex else { return false }
            recentIndex = max(0, index - 1)
            return true
        case KeyCode.right:
            guard let index = recentIndex else { return false }
            recentIndex = min(model.recentCommands.count - 1, index + 1)
            return true
        case KeyCode.returnKey, KeyCode.enterKey:
            guard let index = recentIndex else { return false }
            reuseRecent(index)
            return true
        default:
            return false
        }
    }

    private func activateResult(_ entry: Entry) {
        if entry.isCalculatorError { return }
        if entry.id == Model.emptyTrashID {
            enterRequest("emp")
        } else {
            model.run(entry)
            close()
        }
    }

    private var searchContent: some View {
        let hidden = model.hiddenMatches()
        return VStack(spacing: 0) {
            LauncherHeader(appearance: appearance) {
                TextField("", text: $model.query)
                    .textFieldStyle(.plain)
                    .font(appearance.inputFont)
                    .foregroundColor(appearance.headerForeground)
                    .accessibilityLabel(Text("Search"))
                    .accessibilityIdentifier("launcher.search")
                    .overlay(alignment: .leading) {
                        if model.query.isEmpty {
                            Text("Search · add · proj · clip · emp")
                                .font(appearance.placeholderFont)
                                .foregroundColor(appearance.placeholderColor)
                                .lineLimit(1)
                                .allowsHitTesting(false)
                        }
                    }
                    .focused($focus)
                    .onChange(of: model.query) { _, value in
                        model.selected = 0
                        clickedID = nil
                        recentIndex = nil
                        if value.lowercased() == "clip" {
                            enterRequest("clip")
                        } else if ["add ", "proj "].contains(value.lowercased()) {
                            enterRequest(value.trimmingCharacters(in: .whitespaces).lowercased())
                        }
                    }
                    .contextMenu {
                        Button("Cut") { NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: nil) }
                        Button("Copy") { NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: nil) }
                        Button("Paste") { NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: nil) }
                        Divider()
                        Button("Select All") { NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil) }
                    }
            }

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        recentCommandsRow
                        if model.matches.isEmpty && hidden.isEmpty {
                            Text(LocalizedStringKey(model.isScanning ? "Searching…" : "No results"))
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding()
                        }
                        ForEach(Array(model.matches.enumerated()), id: \.element.id) { index, entry in
                            resultRow(entry, index: index, selected: recentIndex == nil && index == model.selected)
                                .id(entry.id)
                        }
                        if !hidden.isEmpty {
                            hiddenMatchesSection(hidden)
                        }
                    }
                    .padding(8)
                }
                .frame(maxHeight: .infinity)
                .onChange(of: model.selected) { _, value in
                    if model.matches.indices.contains(value) {
                        proxy.scrollTo(model.matches[value].id, anchor: .center)
                    }
                }
                .onChange(of: recentIndex != nil) { _, showingRecent in
                    if showingRecent {
                        proxy.scrollTo("keylight:recent-commands", anchor: .top)
                    }
                }
            }
        }
        .overlay(alignment: .bottom) { transientNoticeOverlay }
        .animation(reduceMotion ? nil : LauncherMotion.transition, value: model.excludedNotice != nil)
        .animation(reduceMotion ? nil : LauncherMotion.transition, value: model.clipboard.limitNotice)
        .onAppear {
            setSearchKeyHandler { searchKey($0) }
            focus = false
            DispatchQueue.main.async { focus = true }
        }
        .onDisappear { setSearchKeyHandler(nil) }
        .onKeyPress(.escape) { close(); return .handled }
        .onKeyPress(keys: [.upArrow, .downArrow]) { press in
            guard press.modifiers.intersection([.command, .control, .option, .shift]).isEmpty else { return .ignored }
            return moveSelection(down: press.key == .downArrow) ? .handled : .ignored
        }
        .onKeyPress(.tab) {
            if let command = typedCommand {
                enterRequest(command)
                return .handled
            }
            return .ignored
        }
        .onKeyPress(.return) {
            if let command = typedCommand {
                enterRequest(command)
            } else if model.matches.indices.contains(model.selected) {
                activateResult(model.matches[model.selected])
            }
            return .handled
        }
    }

    @ViewBuilder private var recentCommandsRow: some View {
        if !model.recentCommands.isEmpty {
            ScrollViewReader { recentProxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(model.recentCommands.enumerated()), id: \.offset) { index, value in
                            RecentCommandChip(value: value, selected: recentIndex == index, appearance: appearance) {
                                reuseRecent(index)
                            }
                            .id(index)
                        }
                    }
                }
                .onChange(of: recentIndex) { _, index in
                    if let index { recentProxy.scrollTo(index) }
                }
            }
            .padding(.horizontal, 4)
            .padding(.bottom, 4)
            .id("keylight:recent-commands")
        }
    }

    @ViewBuilder private var transientNoticeOverlay: some View {
        if let notice = model.excludedNotice {
            noticePill(notice, isError: false) { model.dismissExcludedNotice() }
                .transition(reduceMotion ? .identity : .opacity)
        } else if model.clipboard.limitNotice {
            noticePill(NSLocalizedString("Clipboard history is near 2 GB; oldest entries were removed.", comment: ""), isError: false) {
                model.clipboard.dismissNotice()
            }
            .transition(reduceMotion ? .identity : .opacity)
        } else if let error = model.clipboard.error {
            noticePill(error, isError: true) { model.clipboard.error = nil }
                .transition(reduceMotion ? .identity : .opacity)
        }
    }

    private func noticePill(_ text: String, isError: Bool, action: @escaping () -> Void) -> some View {
        let shape = RoundedRectangle(cornerRadius: min(appearance.rowCornerRadius, 10))
        return Text(verbatim: text)
            .font(.caption.weight(.medium))
            .foregroundStyle(isError ? Color.red : appearance.foreground)
            .lineLimit(1)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(appearance.background.opacity(0.95), in: shape)
            .overlay(shape.strokeBorder(isError ? Color.red.opacity(0.55) : appearance.border, lineWidth: 1))
            .padding(.bottom, 10)
            .padding(.horizontal, 12)
            .onTapGesture(perform: action)
    }

    @ViewBuilder private func sourceBadge(_ text: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: min(appearance.rowCornerRadius, 6))
        Text(verbatim: text)
            .font(.system(size: 11.5, weight: .bold))
            .foregroundStyle(appearance.dark ? Color.black : Color.white)
            .fixedSize()
            .padding(.horizontal, 6)
            .frame(height: 20)
            .background(appearance.foreground.opacity(0.86), in: shape)
            .overlay(shape.strokeBorder(appearance.foreground, lineWidth: 0.75))
    }

    @ViewBuilder private func resultRow(_ entry: Entry, index: Int, selected: Bool) -> some View {
        SearchResultRow(
            entry: entry,
            selected: selected,
            appearance: appearance,
            reduceMotion: reduceMotion,
            nameContent: matchText(entry.name),
            badge: entry.sourceBadge.map { AnyView(sourceBadge($0)) },
            accessibilityText: accessibilityLabel(for: entry),
            action: {
                if clickedID == entry.id && model.selected == index {
                    activateResult(entry)
                } else if entry.isCalculator && model.selected == index && !entry.isCalculatorError {
                    activateResult(entry)
                } else {
                    model.selected = index
                    recentIndex = nil
                    clickedID = entry.id
                    focus = true
                }
            }
        )
    }

    private func accessibilityLabel(for entry: Entry) -> String {
        if let expr = entry.calculatorExpression {
            return entry.isCalculatorError ? "\(expr), \(entry.name)" : "\(expr) equals \(entry.name)"
        }
        if let badge = entry.sourceBadge {
            return "\(entry.name), \(badge)"
        }
        return entry.name
    }

    @ViewBuilder private func hiddenMatchesSection(_ hidden: [Entry]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Divider().padding(.vertical, 4)
            Text("Hidden")
                .font(.caption.weight(.semibold))
                .foregroundStyle(appearance.rowForeground.opacity(0.6))
                .padding(.horizontal, 12)
            ForEach(hidden) { entry in
                HStack(spacing: 10) {
                    Image(nsImage: entry.icon)
                        .renderingMode(entry.isAction ? .template : .original)
                        .resizable()
                        .frame(width: 22, height: 22)
                        .foregroundStyle(appearance.rowForeground.opacity(0.7))
                        .opacity(0.7)
                    Text(entry.name)
                        .font(appearance.rowFont)
                        .foregroundStyle(appearance.rowForeground.opacity(0.78))
                        .lineLimit(1)
                    if let badge = entry.sourceBadge {
                        sourceBadge(badge)
                    }
                    Spacer()
                    Button {
                        if model.setAppVisible(path: entry.id, visible: true) {
                            model.refresh()
                        }
                    } label: {
                        let shape = RoundedRectangle(cornerRadius: min(appearance.rowCornerRadius, 8))
                        Text("Restore")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(appearance.rowForeground)
                            .padding(.horizontal, 10)
                            .frame(height: 26)
                            .background(appearance.foreground.opacity(appearance.dark ? 0.1 : 0.06), in: shape)
                            .overlay(shape.strokeBorder(appearance.border.opacity(0.75), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .frame(height: 40)
                .help(entry.id)
            }
        }
    }
}

private struct SearchResultRow: View {
    let entry: Entry
    let selected: Bool
    let appearance: LauncherAppearance
    let reduceMotion: Bool
    let nameContent: Text
    let badge: AnyView?
    let accessibilityText: String
    let action: () -> Void
    @State private var hovered = false

    private var showSelection: Bool { selected && !entry.isCalculatorError }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                if appearance.nothing {
                    Circle()
                        .fill(showSelection ? appearance.accent : .clear)
                        .frame(width: 6, height: 6)
                }
                Image(nsImage: entry.icon)
                    .renderingMode(entry.isAction ? .template : .original)
                    .resizable()
                    .frame(width: 29, height: 29)
                    .foregroundStyle(entry.isCalculatorError ? Color.red : appearance.rowForeground)

                if let expr = entry.calculatorExpression {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: entry.isCalculatorError ? entry.name : "= \(entry.name)")
                            .font(appearance.rowFont.monospacedDigit())
                            .foregroundStyle(entry.isCalculatorError ? Color.red : appearance.rowForeground)
                            .lineLimit(1)
                        Text(verbatim: expr)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(appearance.rowForeground.opacity(0.7))
                            .lineLimit(1)
                    }
                    Spacer()
                    if !entry.isCalculatorError {
                        HStack(spacing: 5) {
                            Text("Copy")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(appearance.rowForeground.opacity(0.78))
                            if selected {
                                Text("↵")
                                    .font(.system(size: 16, weight: .medium))
                                    .foregroundStyle(appearance.nothing ? appearance.accent : appearance.rowForeground)
                            }
                        }
                    }
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        nameContent
                            .font(appearance.rowFont)
                            .lineLimit(1)
                        if let badge { badge }
                    }
                    Spacer()
                    if selected {
                        Text("↵")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(appearance.nothing ? appearance.accent : appearance.rowForeground)
                    }
                }
            }
            .foregroundStyle(appearance.rowForeground)
            .padding(.horizontal, 12)
            .frame(height: 45)
            .background(
                showSelection
                    ? appearance.selection
                    : (hovered && !entry.isCalculatorError ? appearance.foreground.opacity(appearance.dark ? 0.06 : 0.04) : .clear)
            )
            .clipShape(RoundedRectangle(cornerRadius: appearance.rowCornerRadius))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .animation(reduceMotion ? nil : LauncherMotion.feedback, value: hovered)
        .help(entry.isAction ? "" : entry.id)
        .accessibilityLabel(Text(verbatim: accessibilityText))
        .accessibilityAddTraits(showSelection ? .isSelected : [])
    }
}

final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    var showSettings: (() -> Void)?
    var excludeSelected: ((UndoManager?) -> Void)?
    var refreshApps: (() -> Void)?
    var requestBackspace: (() -> Bool)?
    var clipboardKey: ((UInt16) -> Bool)?
    var searchKeyHandler: ((UInt16) -> Bool)?

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown,
           event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
           (firstResponder as? NSTextView)?.hasMarkedText() != true,
           event.keyCode != KeyCode.keyC,
           clipboardKey?(event.keyCode) == true {
            return
        }
        if event.type == .keyDown,
           event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
           let editor = firstResponder as? NSTextView,
           !editor.hasMarkedText(),
           searchKeyHandler?(event.keyCode) == true {
            return
        }
        // The field editor consumes an empty Backspace before SwiftUI onKeyPress.
        if event.type == .keyDown,
           event.keyCode == KeyCode.backspace,
           event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
           let editor = firstResponder as? NSTextView,
           !editor.hasMarkedText(),
           requestBackspace?() == true {
            return
        }
        if event.type == .keyDown, handleEditingKey(event) { return }
        if event.type == .rightMouseDown,
           let editor = firstResponder as? NSTextView,
           editor.bounds.contains(editor.convert(event.locationInWindow, from: nil)) {
            let menu = NSMenu()
            let actions: [(String, Selector)] = [
                ("Cut", #selector(NSText.cut(_:))),
                ("Copy", #selector(NSText.copy(_:))),
                ("Paste", #selector(NSText.paste(_:))),
                ("Select All", #selector(NSText.selectAll(_:))),
            ]
            for (title, action) in actions {
                let item = NSMenuItem(title: NSLocalizedString(title, comment: ""), action: action, keyEquivalent: "")
                item.target = editor
                menu.addItem(item)
            }
            NSMenu.popUpContextMenu(menu, with: event, for: editor)
            return
        }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if handleEditingKey(event) { return true }
        return super.performKeyEquivalent(with: event)
    }

    private func handleEditingKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let key = event.charactersIgnoringModifiers?.lowercased()

        if key == "c",
           flags == .command,
           (firstResponder as? NSTextView)?.selectedRange().length ?? 0 == 0,
           (firstResponder as? NSTextView)?.hasMarkedText() != true,
           clipboardKey?(KeyCode.keyC) == true {
            return true
        }
        if event.charactersIgnoringModifiers == ",", flags == .command {
            showSettings?()
            return true
        }
        if key == "q", flags == .command {
            NSApp.terminate(nil)
            return true
        }
        if key == "r", flags == .command {
            refreshApps?()
            return true
        }
        if key == "h", flags == [.command, .shift] {
            excludeSelected?(firstResponder?.undoManager)
            return true
        }
        if key == "z", flags == .command, let manager = firstResponder?.undoManager, manager.canUndo {
            manager.undo()
            return true
        }
        if flags == .command, let editor = firstResponder as? NSTextView {
            let action: Selector?
            switch key {
            case "x": action = #selector(NSText.cut(_:))
            case "c": action = #selector(NSText.copy(_:))
            case "v": action = #selector(NSText.paste(_:))
            case "a": action = #selector(NSText.selectAll(_:))
            default: action = nil
            }
            if let action, editor.tryToPerform(action, with: nil) { return true }
        }
        return false
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = Model()
    var eventHandler: EventHandlerRef?
    var panel: NSPanel?
    var settings: NSWindow?

    func applicationDidFinishLaunching(_ note: Notification) {
        NSApp.setActivationPolicy(.accessory)
        if CommandLine.arguments.contains("--preview-light") {
            NSApp.appearance = NSAppearance(named: .aqua)
        }
        if CommandLine.arguments.contains("--preview-dark") {
            NSApp.appearance = NSAppearance(named: .darkAqua)
        }
        if let url = Bundle.main.url(forResource: "Doto", withExtension: "ttf") {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }

        var spec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let handlerStatus = InstallEventHandler(
            GetEventDispatcherTarget(),
            { _, event, ctx in
                guard let event, let ctx else { return OSStatus(eventNotHandledErr) }
                var id = EventHotKeyID()
                let result = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &id
                )
                guard result == noErr, id.signature == 0x4B4C4954, id.id == 1 else {
                    return OSStatus(eventNotHandledErr)
                }
                let app = Unmanaged<AppDelegate>.fromOpaque(ctx).takeUnretainedValue()
                DispatchQueue.main.async { app.toggle() }
                return noErr
            },
            1,
            &spec,
            Unmanaged.passUnretained(self).toOpaque(),
            &eventHandler
        )
        if handlerStatus != noErr {
            model.error = "Shortcut event handler failed (\(handlerStatus))."
        }

        model.registerHotKey()
        model.refresh()
        if model.clipboardHistoryEnabled {
            model.clipboard.start()
        }
        if CommandLine.arguments.contains("--preview-search") {
            DispatchQueue.main.async { self.toggle() }
        }
        if CommandLine.arguments.contains("--preview-settings") {
            DispatchQueue.main.async { self.openSettings() }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if panel?.isVisible != true { toggle() }
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.clipboard.finish()
        model.requests.persistDraft()
    }

    @objc func openSearch() { toggle() }
    @objc func refreshApps() { model.refresh() }

    func toggle() {
        if let existing = panel, existing.isVisible {
            model.requests.persistDraft()
            let wasKey = existing.isKeyWindow
            existing.orderOut(nil)
            if wasKey { return }
        }
        model.query = ""
        model.selected = 0

        let p = KeyPanel(
            contentRect: NSRect(x: 0, y: 0, width: LauncherAppearance.width, height: LauncherAppearance.height),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        let content = SearchView(
            model: model,
            close: { [weak self] in
                self?.model.requests.persistDraft()
                self?.panel?.orderOut(nil)
            },
            setRequestBackspace: { [weak p] callback in p?.requestBackspace = callback },
            setClipboardKey: { [weak p] callback in p?.clipboardKey = callback },
            setSearchKeyHandler: { [weak p] callback in p?.searchKeyHandler = callback }
        )
        p.refreshApps = { [weak self] in self?.model.refresh() }
        p.showSettings = { [weak self] in
            self?.model.requests.persistDraft()
            self?.panel?.orderOut(nil)
            self?.openSettings()
        }
        p.excludeSelected = { [weak self] manager in
            self?.model.excludeSelectedApp(undoManager: manager)
        }
        p.isFloatingPanel = true
        p.level = .floating
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.hidesOnDeactivate = !CommandLine.arguments.contains("--preview-fixed")
        p.contentView = NSHostingView(rootView: content)
        p.center()
        panel = p
        NSApp.activate(ignoringOtherApps: true)
        p.makeKeyAndOrderFront(nil)
    }

    @objc func openSettings() {
        if settings == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 760, height: 600),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            window.title = NSLocalizedString("Settings", comment: "")
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: SettingsView(model: model))
            window.center()
            settings = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settings?.makeKeyAndOrderFront(nil)
    }
}

#if !KEYLIGHT_FIXTURE
@main struct KeylightMain {
    @MainActor static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        if let first = args.first, !first.hasPrefix("--preview-") && !first.hasPrefix("-psn_") {
            exit(CLI.run(args))
        }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
#endif
