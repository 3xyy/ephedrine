import SwiftUI
import EphedrineCore

// The Settings window: a sidebar with a search, and one page of rows. What's
// on which page, and what it says, is in core SettingsCatalog.swift; each
// setting's control is in SettingsControls.swift. No @State (see SettingsUI).

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    let controller: AppController
    @ObservedObject var clock: SettingsClock
    @ObservedObject var ui: SettingsUI

    var body: some View {
        // The safe area's top is the title bar; the sidebar runs under it.
        GeometryReader { geo in
            HStack(spacing: 0) {
                SettingsSidebar(ui: ui, attention: controller.settingsAttention, titleHeight: max(geo.safeAreaInsets.top, 28))
                    .frame(width: 214)
                SettingsColors.separator.frame(width: 0.5)
                ScrollView {
                    SettingsContent(settings: settings, controller: controller, ui: ui, now: clock.now)
                        .padding(.horizontal, 28)
                        .padding(.top, 30)
                        .padding(.bottom, 28)
                        .frame(maxWidth: 760, alignment: .topLeading)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .id(ui.query.isEmpty ? ui.page.rawValue : "search")   // each page opens at its top
            }
            .ignoresSafeArea(.container, edges: .top)
        }
        .background(SettingsColors.window.ignoresSafeArea())
    }
}

/// The search and the pages in their groups. A page in `attention` gets an
/// orange dot. ⌘F goes to the search, Esc empties it, ⌘1 to ⌘9 pick a page.
struct SettingsSidebar: View {
    @ObservedObject var ui: SettingsUI
    let attention: Set<SettingsPage>
    let titleHeight: CGFloat
    @FocusState private var searching: Bool   // a property wrapper, not a macro: fine under the Command Line Tools

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(SettingsColors.tertiaryText).accessibilityHidden(true)
                TextField("Search settings", text: $ui.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .focused($searching)
                    .onExitCommand { ui.query = "" }
                    .accessibilityLabel("Search settings")
                if !ui.query.isEmpty {
                    Button { ui.query = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 12)) }
                        .buttonStyle(.plain)
                        .foregroundStyle(SettingsColors.tertiaryText)
                        .accessibilityLabel("Clear the search")
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(SettingsColors.field))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(searching ? SettingsColors.focusRing : SettingsColors.edge, lineWidth: searching ? 2 : 0.5))
            .background(Button("Search settings") { searching = true }.keyboardShortcut("f", modifiers: .command).opacity(0).accessibilityHidden(true))
            .padding(.horizontal, 12)
            .padding(.top, titleHeight + 10)
            .padding(.bottom, 8)
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(Array(SettingsPage.allCases.enumerated()), id: \.element) { i, p in
                        if i > 0, p.group != SettingsPage.allCases[i - 1].group {
                            Text(p.group)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(SettingsColors.tertiaryText)
                                .padding(.horizontal, 10).padding(.top, 12).padding(.bottom, 3)
                                .accessibilityAddTraits(.isHeader)
                        }
                        if i < 9 { row(p).keyboardShortcut(KeyEquivalent(Character(String(i + 1))), modifiers: .command) } else { row(p) }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 14)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(SettingsColors.bar)
    }

    private func row(_ p: SettingsPage) -> some View {
        let selected = ui.query.isEmpty && ui.page == p, flagged = attention.contains(p)
        return Button { ui.page = p; ui.query = "" } label: {
            HStack(spacing: 8) {
                Image(systemName: p.symbol).font(.system(size: 13)).frame(width: 20)
                Text(p.title).font(.system(size: 13, weight: selected ? .semibold : .regular)).lineLimit(1)
                Spacer(minLength: 4)
                if flagged { Circle().fill(SettingsColors.warn).frame(width: 7, height: 7) }
            }
            .foregroundStyle(selected ? SettingsColors.clayOnSoft : SettingsColors.text)
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(selected ? SettingsColors.claySoft : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(p.title + (flagged ? ", needs attention" : ""))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The page, or what the search found.
struct SettingsContent: View {
    @ObservedObject var settings: AppSettings
    let controller: AppController
    @ObservedObject var ui: SettingsUI
    let now: Date   // changes every second, so what's shown follows the Mac

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if ui.query.trimmingCharacters(in: .whitespaces).isEmpty { page(ui.page) } else { results }
        }
        .task {
            controller.refreshCmux()
            controller.refreshHotspot()
            await readNotificationState()
        }
    }

    @ViewBuilder private func page(_ p: SettingsPage) -> some View {
        let intro = intro(p), hidden = hiddenSettings(searching: false)
        heading(p.title, intro)
        if let b = banner(p) { b }
        ForEach(p.sections, id: \.title) { s in
            let ids = s.ids.filter { !hidden.contains($0) }
            if !ids.isEmpty { section(s.title, ids, note: s.note) }
        }
    }

    @ViewBuilder private var results: some View {
        let found = searchSettings(ui.query, hidden: hiddenSettings(searching: true))
        let n = found.reduce(0) { $0 + $1.ids.count }
        heading("Search", n == 0 ? "Nothing found. Try another word, like “battery” or “lid”."
                : n == 1 ? "1 setting found. You can change it right here." : "\(n) settings found. You can change them right here.")
        ForEach(found, id: \.page) { r in
            ForEach(r.page.sections.filter { s in s.ids.contains { r.ids.contains($0) } }, id: \.title) { s in
                section(s.title.isEmpty ? r.page.title : r.page.title + " › " + s.title, r.ids.filter { s.ids.contains($0) }, note: nil, opens: r.page)
            }
        }
    }

    private func heading(_ title: String, _ intro: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 21, weight: .semibold)).foregroundStyle(SettingsColors.text).accessibilityAddTraits(.isHeader)
            if !intro.isEmpty {
                Text(intro).font(.system(size: 13)).foregroundStyle(SettingsColors.secondaryText).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// `opens`: in the results the title is a button to the whole page.
    private func section(_ title: String, _ ids: [SettingID], note: String?, opens: SettingsPage? = nil) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            if let opens {
                Button { ui.page = opens; ui.query = "" } label: {
                    HStack(spacing: 4) {
                        Text(title).font(.system(size: 12.5, weight: .semibold))
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(SettingsColors.clay)
                .accessibilityLabel("Open \(title)")
            } else if !title.isEmpty {
                Text(title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(SettingsColors.secondaryText).accessibilityAddTraits(.isHeader)
            }
            SettingsCard {
                ForEach(ids) { id in row(id, first: id == ids.first) }
            }
            if let note {
                Text(note).font(.system(size: 11.5)).foregroundStyle(SettingsColors.tertiaryText).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 2)
            }
        }
    }

    private func row(_ id: SettingID, first: Bool) -> some View {
        let info = id.info, live = live(id)
        return VStack(alignment: .leading, spacing: 0) {
            SettingsRow(info.title, subtitle: live.short ?? info.short, warning: live.warning, more: live.more ?? info.more,
                        open: Binding(get: { ui.openMore.contains(id) },
                                      set: { if $0 { ui.openMore.insert(id) } else { ui.openMore.remove(id) } }),
                        line: !first) { control(id).disabled(live.disabled) }   // "More" still opens
            extra(id).disabled(live.disabled)
        }
        .opacity(live.disabled ? 0.55 : 1)
    }
}
