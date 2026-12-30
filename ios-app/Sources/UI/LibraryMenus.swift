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
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 14, alignment: .center)
                            .opacity(value == selected ? 1 : 0)
                        Text(value)
                            .font(.reference(13)).referenceTracking(13)
                            .foregroundStyle(.white)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 38)
                    .contentShape(Rectangle())
                }
                .accessibilityAddTraits(value == selected ? .isSelected : [])
            }
        }
        .padding(.vertical, 8)
        .libraryMenuSurface()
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
            row("Objekte auswählen", symbol: "checkmark.circle", symbolSize: 19, action: selectObjects)
            separator
            row("Raster", symbol: "square.grid.2x2", symbolSize: 16, selected: !listLayout) { setLayout(false) }
            row("Liste", symbol: "list.bullet", symbolSize: 16, selected: listLayout) { setLayout(true) }
            separator
            ForEach(LibrarySort.allCases, id: \.self) { criterion in
                row(
                    criterion.rawValue,
                    symbol: sort == criterion ? (ascending ? "chevron.up" : "chevron.down") : nil,
                    symbolSize: 13,
                    symbolWeight: .medium,
                    selected: sort == criterion
                ) { setSort(criterion) }
            }
        }
        .padding(.vertical, 8)
        .libraryMenuSurface()
    }
    private var separator: some View {
        Rectangle()
            .fill(Color(hex: "#323235"))
            .frame(height: 0.75)
            .padding(.horizontal, 16)
            .frame(height: 15)
    }
    private func row(
        _ title: String,
        symbol: String?,
        symbolSize: CGFloat = 16,
        symbolWeight: Font.Weight = .light,
        selected: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 0) {
                Image(systemName: "checkmark")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 14, alignment: .center)
                    .opacity(selected ? 1 : 0)
                    .padding(.trailing, 8)
                Group {
                    if let symbol {
                        Image(systemName: symbol)
                            .font(.system(size: symbolSize, weight: symbolWeight))
                            .foregroundStyle(.white)
                    } else {
                        Color.clear
                    }
                }
                .frame(width: 20, height: 20, alignment: .center)
                .padding(.trailing, 10)
                Text(title)
                    .font(.reference(13)).referenceTracking(13)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.leading, 14)
            .padding(.trailing, 16)
            .frame(height: 38)
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private extension View {
    func libraryMenuSurface() -> some View {
        self.font(.reference(13))
            .foregroundStyle(.white)
            .buttonStyle(.solidPlain)
            .frame(width: 232)
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: PopoverMetrics.radius, style: .continuous)
                        .fill(.ultraThinMaterial)
                    RoundedRectangle(cornerRadius: PopoverMetrics.radius, style: .continuous)
                        .fill(Theme.surface.opacity(0.76))
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: PopoverMetrics.radius, style: .continuous)
                    .stroke(.white.opacity(0.12), lineWidth: 0.75)
            }
            .shadow(color: .black.opacity(0.32), radius: 20, y: 10)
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

    private let surfaceColor = Theme.surface
    private let cardColor = Theme.card
    private let dividerColor = Theme.divider

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Card 1: Profile header
            HStack(spacing: 12) {
                Text("NM")
                    .font(.reference(14, .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(Color(hex: "display-p3:#9A5235"), in: Circle())
                VStack(alignment: .leading, spacing: 4) {
                    Text("NullMini")
                        .font(.reference(15, .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text("Lokal")
                        .font(.reference(10, .bold))
                        .foregroundStyle(Theme.surface)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(.white, in: Capsule())
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(cardColor, in: RoundedRectangle(cornerRadius: 22, style: .continuous))

            // Card 2: Settings, Templates, Cloud & Backup, Integrations, Trash
            VStack(spacing: 0) {
                menuRow("Einstellungen", symbol: "slider.horizontal.3") { onSelectSheet(.settings) }
                cardDivider
                menuRow("Notizbuch-Vorlagen verwalten", symbol: "doc") { onSelectSheet(.templates) }
                cardDivider
                menuRow("Cloud & Backup", symbol: "cloud") { onSelectSheet(.cloudBackup) }
                cardDivider
                menuRow("Integrations", symbol: "point.3.connected.trianglepath.dotted") { onSelectSheet(.integrations) }
                cardDivider
                menuRow("Papierkorb", symbol: "trash", action: onNavigateTrash)
            }
            .background(cardColor, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))

            // Card 3: Über (matching Goodnotes Menü layout)
            VStack(spacing: 0) {
                menuRow("Über", symbol: "info.circle", trailingExternal: true) { onSelectSheet(.about) }
            }
            .background(cardColor, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .padding(12)
        .frame(width: 360)
        .foregroundStyle(.white)
        .buttonStyle(.solidPlain)
        .background(surfaceColor, in: RoundedRectangle(cornerRadius: PopoverMetrics.radius, style: .continuous))
        .paintsPopover(surfaceColor)
    }

    private var cardDivider: some View {
        Rectangle()
            .fill(dividerColor)
            .frame(height: 0.5)
            .padding(.leading, 18)
    }

    private func menuRow(_ title: String, symbol: String, trailingExternal: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(.system(size: 19, weight: .light))
                    .foregroundStyle(.white)
                    .frame(width: 24, alignment: .center)
                Text(title)
                    .font(.reference(16))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Spacer(minLength: 8)
                if trailingExternal {
                    Image(systemName: "arrow.up.forward.square")
                        .font(.system(size: 16, weight: .light))
                        .foregroundStyle(Color(hex: "#9A9AA0"))
                }
            }
            .padding(.horizontal, 16)
            .frame(height: 52)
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
    /// Lets the library dim its other controls while this menu is open.
    var onPresentedChange: (Bool) -> Void = { _ in }

    @State private var menuPresented = false
    @State private var activeSheet: LibraryProfileSheet?

    var body: some View {
        Button {
            menuPresented.toggle()
        } label: {
            Text("NM")
                .font(.reference(13.5))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(Color(hex: "display-p3:#9A5235"), in: Circle())
                .frame(width: 54, height: 44)
        }
        .accessibilityLabel("Menü")
        .onChange(of: menuPresented) { _, shown in onPresentedChange(shown) }
        // A button that leaves the toolbar with its menu open must not keep the others dimmed.
        .onDisappear { onPresentedChange(false) }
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
                    PopoverSwitch.afterDismissal { activeSheet = sheet }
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
