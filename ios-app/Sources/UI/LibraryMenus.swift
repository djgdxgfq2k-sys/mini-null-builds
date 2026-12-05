import SwiftUI

enum LibraryMenuKind: Hashable { case filter, layout }

struct LibraryMenuAnchorKey: PreferenceKey {
    static var defaultValue: [LibraryMenuKind: Anchor<CGRect>] = [:]
    static func reduce(value: inout [LibraryMenuKind: Anchor<CGRect>], nextValue: () -> [LibraryMenuKind: Anchor<CGRect>]) { value.merge(nextValue(), uniquingKeysWith: { _, new in new }) }
}

enum LibrarySort: String, CaseIterable {
    case created = "Erstellungsdatum", modified = "Letzte Änderung", title = "Titel", kind = "Art"
    func ordered(_ items: [LibraryItem], ascending: Bool) -> [LibraryItem] {
        items.sorted { lhs, rhs in
            let comparison: ComparisonResult
            switch self {
            case .created: comparison = (lhs.created ?? lhs.modified).compare(rhs.created ?? rhs.modified)
            case .modified: comparison = lhs.modified.compare(rhs.modified)
            case .title: comparison = lhs.title.localizedStandardCompare(rhs.title)
            case .kind:
                func rank(_ item: LibraryItem) -> Int { item.folder ? 0 : (item.kind == .whiteboard ? 2 : 1) }
                comparison = rank(lhs) == rank(rhs) ? .orderedSame : (rank(lhs) < rank(rhs) ? .orderedAscending : .orderedDescending)
            }
            if comparison == .orderedSame {
                let title = lhs.title.localizedStandardCompare(rhs.title)
                return title == .orderedSame ? lhs.id < rhs.id : title == .orderedAscending
            }
            return ascending ? comparison == .orderedAscending : comparison == .orderedDescending
        }
    }
}

struct LibraryFilterMenu: View {
    let selected: String
    let select: (String) -> Void
    var body: some View {
        VStack(spacing: 0) {
            ForEach(["Alle", "Dokumente", "Ordner"], id: \.self) { value in
                Button { select(value) } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark").font(.system(size: 11, weight: .medium)).frame(width: 10).opacity(value == selected ? 1 : 0)
                        Text(value); Spacer(minLength: 0)
                    }.padding(.horizontal, 16).frame(height: 34).contentShape(Rectangle())
                }.accessibilityAddTraits(value == selected ? .isSelected : [])
            }
        }.padding(.vertical, 8).libraryMenuSurface()
    }
}

struct LibraryLayoutMenu: View {
    let listLayout: Bool
    let sort: LibrarySort
    let ascending: Bool
    let selectObjects: () -> Void
    let setLayout: (Bool) -> Void
    let setSort: (LibrarySort) -> Void
    var body: some View {
        VStack(spacing: 0) {
            row("Objekte auswählen", symbol: "checkmark.circle", action: selectObjects)
            separator
            row("Raster", symbol: "square.grid.2x2", selected: !listLayout) { setLayout(false) }
            row("Liste", symbol: "list.bullet", selected: listLayout) { setLayout(true) }
            separator
            ForEach(LibrarySort.allCases, id: \.self) { criterion in
                row(criterion.rawValue, symbol: sort == criterion ? (ascending ? "chevron.up" : "chevron.down") : nil, selected: sort == criterion) { setSort(criterion) }
            }
        }.padding(.vertical, 8).libraryMenuSurface()
    }
    private var separator: some View { Rectangle().fill(.white.opacity(0.1)).frame(height: 0.5).padding(.horizontal, 20).frame(height: 17) }
    private func row(_ title: String, symbol: String?, selected: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 0) {
                Image(systemName: "checkmark").font(.system(size: 11, weight: .medium)).frame(width: 10).opacity(selected ? 1 : 0).padding(.trailing, 7)
                Group { if let symbol { Image(systemName: symbol).font(.system(size: title == "Objekte auswählen" ? 18 : (symbol.hasPrefix("chevron") ? 12 : 15))) } else { Color.clear } }.frame(width: 18, height: 20).padding(.trailing, 11)
                Text(title); Spacer(minLength: 0)
            }.padding(.leading, 15).padding(.trailing, 16).frame(height: 34).contentShape(Rectangle())
        }.accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private extension View {
    func libraryMenuSurface() -> some View {
        self.font(.system(size: 13)).foregroundStyle(.white).buttonStyle(.solidPlain).frame(width: 224)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 26))
            .overlay { RoundedRectangle(cornerRadius: 26).stroke(.white.opacity(0.14), lineWidth: 0.5) }
            .shadow(color: .black.opacity(0.2), radius: 16, y: 8)
    }
}

// MARK: - Goodnotes-Style Top-Right Menü Popover & Sheet Wiring

enum LibraryProfileSheet: String, CaseIterable, Identifiable {
    case settings = "Einstellungen"
    case templates = "Notizbuch-Vorlagen verwalten"
    case cloudBackup = "Cloud & Backup"
    case integrations = "Integrations"
    case about = "Über"

    var id: String { rawValue }
}

@MainActor struct LibraryProfileMenuPopover: View {
    let onNavigateDocuments: () -> Void
    let onNavigateTrash: () -> Void
    let onSelectSheet: (LibraryProfileSheet) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "person.fill")
                    .font(.system(size: 17))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(Color(hex: "#9A5235"), in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text("NullMini")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                    Text("Lokales Konto")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            divider

            menuRow("Dokumente", symbol: "folder", action: onNavigateDocuments)
            menuRow("Papierkorb", symbol: "trash", action: onNavigateTrash)

            divider

            menuRow("Einstellungen", symbol: "gearshape") { onSelectSheet(.settings) }
            menuRow("Notizbuch-Vorlagen verwalten", symbol: "doc.on.doc") { onSelectSheet(.templates) }
            menuRow("Cloud & Backup", symbol: "icloud") { onSelectSheet(.cloudBackup) }
            menuRow("Integrations", symbol: "puzzlepiece.extension") { onSelectSheet(.integrations) }

            divider

            menuRow("Über", symbol: "info.circle") { onSelectSheet(.about) }
        }
        .padding(.vertical, 6)
        .frame(width: 280)
        .foregroundStyle(.white)
        .buttonStyle(.solidPlain)
        .background(Theme.popover)
    }

    private var divider: some View {
        Rectangle()
            .fill(.white.opacity(0.1))
            .frame(height: 0.5)
            .padding(.horizontal, 14)
            .padding(.vertical, 4)
    }

    private func menuRow(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 22)
                Text(title)
                    .font(.system(size: 14))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .frame(height: 38)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(title)
    }
}

/// Drop-in replacement for the top-right `Profil` / `Menü` control in `LibraryView`.
@MainActor struct LibraryProfileMenuButton: View {
    var store: LibraryStore? = nil
    var sync: LibrarySyncService? = nil
    @ObservedObject var settings: GoodnotesSettingsStore = .shared
    let onNavigateDocuments: () -> Void
    let onNavigateTrash: () -> Void
    var onSynced: () -> Void = {}

    @State private var menuPresented = false
    @State private var activeSheet: LibraryProfileSheet?

    var body: some View {
        Button {
            menuPresented.toggle()
        } label: {
            Image(systemName: "person.fill")
                .font(.system(size: 16))
                .frame(width: 32, height: 32)
                .background(Color(hex: "#9A5235"), in: Circle())
                .frame(width: 46, height: 40)
        }
        .accessibilityLabel("Menü")
        .goodnotesPopover(isPresented: $menuPresented, arrowEdge: .top) {
            LibraryProfileMenuPopover(
                onNavigateDocuments: {
                    menuPresented = false
                    onNavigateDocuments()
                },
                onNavigateTrash: {
                    menuPresented = false
                    onNavigateTrash()
                },
                onSelectSheet: { sheet in
                    menuPresented = false
                    activeSheet = sheet
                }
            )
        }
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .settings:
                GoodnotesSettingsSheet(settings: settings, store: store)
            case .templates:
                TemplateManagerView(customStore: .shared, settings: settings)
            case .cloudBackup:
                CloudBackupView(settings: settings, store: store, sync: sync, onSynced: onSynced)
            case .integrations:
                IntegrationsView(settings: settings)
            case .about:
                AboutNullMiniView(store: store)
            }
        }
    }
}
