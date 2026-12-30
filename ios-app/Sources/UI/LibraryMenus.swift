import SwiftUI

enum LibraryMenuKind: Hashable {
    case filter, layout

    // IMG_0862 / 0863 at 2×: the first row is centred 25 pt below the top.
    static let width: CGFloat = 224
    static let rowHeight: CGFloat = 34
    static let inset: CGFloat = 8
    static let separatorHeight: CGFloat = 17
    static let filters = ["Alle", "Dokumente", "Ordner"]

    var height: CGFloat {
        let rows = self == .filter ? Self.filters.count : 3 + LibrarySort.allCases.count
        let dividers: CGFloat = self == .filter ? 0 : 2
        return 2 * Self.inset + CGFloat(rows) * Self.rowHeight + dividers * Self.separatorHeight
    }
}

/// The panel and its scale anchor share a coordinate system, including after
/// clamping to a small window or moving above the onscreen keyboard.
struct LibraryMenuPlacement {
    let frame: CGRect
    let anchor: UnitPoint

    init(menu: LibraryMenuKind, button: CGRect, available: CGSize) {
        let margin: CGFloat = 16
        let width = min(LibraryMenuKind.width, max(1, available.width - 2 * margin))
        let height = min(menu.height, max(1, available.height - 2 * margin))
        let left = menu == .filter ? button.minX - 2 : button.maxX + 8 - width
        let x = max(margin, min(left, available.width - margin - width))
        let y = max(margin, min(button.minY - 4, available.height - margin - height))
        frame = CGRect(x: x, y: y, width: width, height: height)
        anchor = UnitPoint(x: min(1, max(0, (button.midX - x) / width)),
                           y: min(1, max(0, (button.midY - y) / height)))
    }
}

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
            ForEach(LibraryMenuKind.filters, id: \.self) { value in
                Button { select(value) } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 14, alignment: .center)
                            .opacity(value == selected ? 1 : 0)
                        Text(value)
                            .font(.reference(13.5)).referenceTracking(13.5)
                            .foregroundStyle(.white)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 14)
                    .frame(height: LibraryMenuKind.rowHeight)
                    .contentShape(Rectangle())
                }
                .accessibilityAddTraits(value == selected ? .isSelected : [])
            }
        }
        .padding(.vertical, LibraryMenuKind.inset)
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
        .padding(.vertical, LibraryMenuKind.inset)
    }
    private var separator: some View {
        Rectangle()
            .fill(.white.opacity(0.08))
            .frame(height: 1)
            .padding(.horizontal, 20)
            .frame(height: LibraryMenuKind.separatorHeight)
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
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 14, alignment: .center)
                    .opacity(selected ? 1 : 0)
                    .padding(.trailing, 3.5)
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
                .padding(.trailing, 10.5)
                Text(title)
                    .font(.reference(13.5)).referenceTracking(13.5)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.leading, 14)
            .padding(.trailing, 16)
            .frame(height: LibraryMenuKind.rowHeight)
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

extension View {
    func libraryMenuSurface(size: CGSize) -> some View {
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        return ScrollView(.vertical) { self }
            .scrollBounceBehavior(.basedOnSize)
            .frame(width: size.width, height: size.height)
            .foregroundStyle(.white)
            .buttonStyle(.solidPlain)
            .clipShape(shape)
            .background(Color(hex: "#101012").opacity(0.8), in: shape)
            .background(.ultraThinMaterial, in: shape)
            .overlay { shape.strokeBorder(.white.opacity(0.15), lineWidth: 0.75).allowsHitTesting(false) }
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
