import SwiftUI

/// Category for in-app library notifications shown in `NotificationsSheetView`.
enum NotificationCategory: String, Codable, CaseIterable, Hashable {
    case sync
    case document
    case share
    case system

    var symbolName: String {
        switch self {
        case .sync: return "arrow.triangle.2.circlepath"
        case .document: return "doc.text"
        case .share: return "person.2"
        case .system: return "bell"
        }
    }

    var tintColor: Color {
        switch self {
        case .sync: return Color(hex: "#6FC35D")
        case .document: return Theme.accent
        case .share: return Color(hex: "#C7A5F4")
        case .system: return Color(hex: "#F0CC4A")
        }
    }
}

/// Single notification entry persisted by `NotificationStore`.
struct AppNotification: Identifiable, Codable, Equatable, Hashable {
    let id: String
    var title: String
    var message: String
    var timestamp: Date
    var isRead: Bool
    var isArchived: Bool
    var category: NotificationCategory
    var actionTitle: String?

    init(
        id: String = UUID().uuidString,
        title: String,
        message: String,
        timestamp: Date = Date(),
        isRead: Bool = false,
        isArchived: Bool = false,
        category: NotificationCategory = .system,
        actionTitle: String? = nil
    ) {
        self.id = id
        self.title = title
        self.message = message
        self.timestamp = timestamp
        self.isRead = isRead
        self.isArchived = isArchived
        self.category = category
        self.actionTitle = actionTitle
    }
}

/// Persistent notification store backed by `UserDefaults`, supporting Goodnotes-style
/// multi-select batch operations (`Gelesen`, `Ungelesen`, `Archivieren`).
@MainActor final class NotificationStore: ObservableObject {
    static let shared = NotificationStore()
    static let defaultStorageKey = "nullmini.notifications.v1"

    @Published private(set) var items: [AppNotification] = []
    @Published var isSelecting = false
    @Published var selectedIDs: Set<String> = []

    private let defaults: UserDefaults
    private let storageKey: String

    init(
        defaults: UserDefaults = .standard,
        storageKey: String = NotificationStore.defaultStorageKey,
        initialItems: [AppNotification]? = nil
    ) {
        self.defaults = defaults
        self.storageKey = storageKey
        if let initialItems {
            self.items = initialItems
            persist()
        } else {
            self.items = load()
        }
    }

    /// Active (non-archived) notifications ordered newest first.
    var activeItems: [AppNotification] {
        items
            .filter { !$0.isArchived }
            .sorted { $0.timestamp > $1.timestamp }
    }

    /// Archived notifications ordered newest first.
    var archivedItems: [AppNotification] {
        items
            .filter { $0.isArchived }
            .sorted { $0.timestamp > $1.timestamp }
    }

    /// Count of unread, non-archived notifications.
    var unreadCount: Int {
        activeItems.reduce(0) { $0 + ($1.isRead ? 0 : 1) }
    }

    /// Selected IDs restricted to currently visible (non-archived) notifications.
    var activeSelectedIDs: Set<String> {
        let activeIDs = Set(activeItems.map(\.id))
        return selectedIDs.intersection(activeIDs)
    }

    /// True when every active notification is selected.
    var allActiveSelected: Bool {
        let active = activeItems
        return !active.isEmpty && active.allSatisfy { selectedIDs.contains($0.id) }
    }

    func add(_ notification: AppNotification) {
        items.insert(notification, at: 0)
        persist()
    }

    func post(title: String, message: String, category: NotificationCategory = .system, timestamp: Date = Date()) {
        add(AppNotification(title: title, message: message, timestamp: timestamp, isRead: false, isArchived: false, category: category))
    }

    func toggleSelectionMode() {
        if isSelecting {
            isSelecting = false
            selectedIDs.removeAll()
        } else if !activeItems.isEmpty {
            isSelecting = true
            selectedIDs.removeAll()
        }
    }

    func setSelecting(_ selecting: Bool) {
        isSelecting = selecting && !activeItems.isEmpty
        if !isSelecting {
            selectedIDs.removeAll()
        }
    }

    func toggleSelect(_ id: String) {
        if selectedIDs.contains(id) {
            selectedIDs.remove(id)
        } else if activeItems.contains(where: { $0.id == id }) {
            selectedIDs.insert(id)
        }
    }

    func selectAll() {
        selectedIDs = Set(activeItems.map(\.id))
    }

    func deselectAll() {
        selectedIDs.removeAll()
    }

    func toggleSelectAll() {
        if allActiveSelected {
            deselectAll()
        } else {
            selectAll()
        }
    }

    func markRead(_ ids: Set<String>) {
        guard !ids.isEmpty else { return }
        var changed = false
        for index in items.indices where ids.contains(items[index].id) && !items[index].isRead {
            items[index].isRead = true
            changed = true
        }
        if changed { persist() }
    }

    func markUnread(_ ids: Set<String>) {
        guard !ids.isEmpty else { return }
        var changed = false
        for index in items.indices where ids.contains(items[index].id) && items[index].isRead {
            items[index].isRead = false
            changed = true
        }
        if changed { persist() }
    }

    func archive(_ ids: Set<String>) {
        guard !ids.isEmpty else { return }
        var changed = false
        for index in items.indices where ids.contains(items[index].id) && !items[index].isArchived {
            items[index].isArchived = true
            changed = true
        }
        selectedIDs.subtract(ids)
        if activeItems.isEmpty {
            isSelecting = false
            selectedIDs.removeAll()
        }
        if changed { persist() }
    }

    func unarchive(_ id: String) {
        guard let index = items.firstIndex(where: { $0.id == id }), items[index].isArchived else { return }
        items[index].isArchived = false
        persist()
    }

    func markItemRead(_ id: String) {
        markRead([id])
    }

    func markSelectedRead() {
        let targets = activeSelectedIDs
        guard !targets.isEmpty else { return }
        markRead(targets)
        isSelecting = false
        selectedIDs.removeAll()
    }

    func markSelectedUnread() {
        let targets = activeSelectedIDs
        guard !targets.isEmpty else { return }
        markUnread(targets)
        isSelecting = false
        selectedIDs.removeAll()
    }

    func archiveSelected() {
        let targets = activeSelectedIDs
        guard !targets.isEmpty else { return }
        archive(targets)
        isSelecting = false
        selectedIDs.removeAll()
    }

    func removeAll() {
        items.removeAll()
        selectedIDs.removeAll()
        isSelecting = false
        defaults.removeObject(forKey: storageKey)
    }

    private func load() -> [AppNotification] {
        guard let data = defaults.data(forKey: storageKey) else { return [] }
        return (try? JSONDecoder().decode([AppNotification].self, from: data)) ?? []
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        defaults.set(data, forKey: storageKey)
    }
}

/// Goodnotes-parity `Benachrichtigungen` popover/sheet (`gn-0025`, `gn-0026`):
/// - `#1C1C1E` surface (`375pt × 667pt`), seamless header with plain white `xmark`, a leading
///   `Benachrichtigungen` title, and `#2C2C2E` capsule `Auswählen` pill.
/// - Selection mode header with `Alle auswählen` / `Auswahl aufheben` pill and sky-blue `Fertig` pill.
/// - Flat dark notification list with crisp white outline icons, German timestamps (`dd.MM.yy 'um' HH:mm`),
///   `#3DA6FF` `Mehr erfahren` action text, subtle unread dot, and centered `Keine weiteren Benachrichtigungen` footer.
/// - Selection bottom bar on `#1C1C1E` with `#323235` divider and `Gelesen`, `Ungelesen`, `Archivieren`.
@MainActor struct NotificationsSheetView: View {
    @ObservedObject var store: NotificationStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.closePopover) private var closePopover
    var onClose: (() -> Void)?

    private static let surfaceBackground = Theme.surface
    private static let pillBackground = Color(referenceHex: "#1E1E1F")
    private static let dividerColor = Color(hex: "#323235")
    private static let secondaryText = Color(hex: "#8E8E93")
    private static let accentBlue = Color(hex: "#3DA6FF")
    private static let linkBlue = Color(referenceHex: "#5394DB")

    private static let timestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.dateFormat = "dd.MM.yy 'um' HH:mm"
        return formatter
    }()

    init(store: NotificationStore = .shared, onClose: (() -> Void)? = nil) {
        self.store = store
        self.onClose = onClose
    }

    private func close() {
        store.setSelecting(false)
        if let onClose {
            onClose()
        } else if let closePopover {
            closePopover()
        } else {
            dismiss()
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            contentBody
            if store.isSelecting {
                VStack(spacing: 0) {
                    Rectangle()
                        .fill(Self.dividerColor)
                        .frame(height: 0.5)
                    selectionActionBar
                }
                .transition(LibraryMotion.transition(AnyTransition.move(edge: .bottom).combined(with: .opacity)))
            }
        }
        .animation(LibraryMotion.animation(LibraryMotion.expand), value: store.isSelecting)
        .animation(LibraryMotion.animation(LibraryMotion.reflow), value: store.activeItems.map(\.id))
        .animation(LibraryMotion.animation(LibraryMotion.cross), value: store.unreadCount)
        .frame(width: 375, height: 667)
        .foregroundStyle(.white)
        .background(Self.surfaceBackground)
        .paintsPopover(Self.surfaceBackground)
        .preferredColorScheme(.dark)
        .buttonStyle(.solidPlain)
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            if store.isSelecting {
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        store.toggleSelectAll()
                    }
                } label: {
                    Text(store.allActiveSelected ? "Auswahl aufheben" : "Alle auswählen")
                        .font(.reference(15, .medium)).referenceTracking(15, .medium)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .padding(.horizontal, 14)
                        .frame(height: 43)
                        .background(Self.pillBackground, in: Capsule())
                }
            } else {
                Button { close() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 22, weight: .regular))
                        .foregroundStyle(.white)
                        .frame(width: 43, height: 43)
                        .background(Self.pillBackground, in: Circle())
                        .contentShape(Circle())
                }
                .accessibilityLabel("Schließen")
            }

            if !store.isSelecting {
                Text("Benachrichtigungen")
                    .font(.reference(17, .semibold)).referenceTracking(17, .semibold)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.88)
                    .padding(.leading, 4.5)
            }

            Spacer(minLength: 4)

            if store.isSelecting {
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        store.toggleSelectionMode()
                    }
                } label: {
                    Text("Fertig")
                        .font(.reference(15, .semibold)).referenceTracking(15, .semibold)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .padding(.horizontal, 14)
                        .frame(height: 43)
                        .background(Self.accentBlue, in: Capsule())
                }
                .accessibilityLabel("Fertig")
            } else {
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        store.toggleSelectionMode()
                    }
                } label: {
                    Text("Auswählen")
                        .font(.reference(15, .medium)).referenceTracking(15, .medium)
                        .foregroundStyle(store.activeItems.isEmpty ? Color.white.opacity(0.35) : .white)
                        .lineLimit(1)
                        .padding(.horizontal, 14)
                        .frame(minWidth: 107)
                        .frame(height: 43)
                        .background(Self.pillBackground, in: Capsule())
                }
                .disabled(store.activeItems.isEmpty)
            }
        }
        .padding(.leading, 10.5)
        .padding(.trailing, 9.5)
        .padding(.top, 10.5)
        .padding(.bottom, 4.5)
    }

    @ViewBuilder
    private var contentBody: some View {
        if store.activeItems.isEmpty {
            VStack(spacing: 10) {
                Spacer()
                Image(systemName: "bell.slash")
                    .font(.system(size: 32, weight: .light))
                    .foregroundStyle(Self.secondaryText)
                Text("Keine weiteren Benachrichtigungen")
                    .font(.reference(11.5)).referenceTracking(11.5)
                    .foregroundStyle(Self.secondaryText)
                    .multilineTextAlignment(.center)
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 24)
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(store.activeItems) { item in
                        notificationRow(item)
                        if item.id != store.activeItems.last?.id {
                            Rectangle()
                                .fill(Self.dividerColor.opacity(0.55))
                                .frame(height: 0.5)
                                .padding(.leading, store.isSelecting ? 86 : 56)
                        }
                    }

                    Text("Keine weiteren Benachrichtigungen")
                        .font(.reference(11.5)).referenceTracking(11.5)
                        .foregroundStyle(Self.secondaryText)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 32)
                        .padding(.bottom, 24)
                }
                .padding(.top, 6)
            }
            .scrollIndicators(.hidden)
        }
    }

    private func notificationRow(_ item: AppNotification) -> some View {
        let isSelected = store.selectedIDs.contains(item.id)
        let trimmedMessage = item.message.trimmingCharacters(in: .whitespacesAndNewlines)
        let actionLabel: String? = {
            if let explicit = item.actionTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !explicit.isEmpty {
                return explicit
            }
            if trimmedMessage == "Mehr erfahren" {
                return "Mehr erfahren"
            }
            return nil
        }()
        let bodyMessage: String? = {
            guard !trimmedMessage.isEmpty, trimmedMessage != "Mehr erfahren" else { return nil }
            return trimmedMessage
        }()

        return Button {
            if store.isSelecting {
                store.toggleSelect(item.id)
            } else {
                store.markItemRead(item.id)
            }
        } label: {
            HStack(alignment: .center, spacing: 14) {
                if store.isSelecting {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 21, weight: .regular))
                        .foregroundStyle(isSelected ? Self.accentBlue : Color(hex: "#636366"))
                        .frame(width: 24, height: 24)
                        .contentTransition(.symbolEffect(.replace))
                        .animation(LibraryMotion.animation(LibraryMotion.cross), value: isSelected)
                        .transition(.opacity)
                }

                HStack(alignment: .top, spacing: 16) {
                    categoryIcon(item.category)
                        .foregroundStyle(.white)
                        .frame(width: 24, height: 24, alignment: .center)
                        .padding(.top, -1.5)

                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .top, spacing: 8) {
                            Text(item.title)
                                .font(.reference(16.5)).referenceTracking(16.5)
                                .foregroundStyle(.white)
                                .lineSpacing(1)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)

                            if !item.isRead {
                                Spacer(minLength: 4)
                                Circle()
                                    .fill(Self.accentBlue)
                                    .frame(width: 7, height: 7)
                                    .padding(.top, 6)
                                    .accessibilityLabel("Ungelesen")
                                    .transition(.opacity)
                            }
                        }

                        if let bodyMessage {
                            Text(bodyMessage)
                                .font(.reference(13.5))
                                .foregroundStyle(Self.secondaryText)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }

                        Text(Self.timestampFormatter.string(from: item.timestamp))
                            .font(.reference(13, .medium))
                            .foregroundStyle(Self.secondaryText)
                            .padding(.top, 10)

                        if let actionLabel {
                            Text(actionLabel)
                                .font(.reference(15))
                                .foregroundStyle(Self.linkBlue)
                                .padding(.top, -1)
                        }
                    }

                    Spacer(minLength: 0)
                }
            }
            .padding(.leading, 26)
            .padding(.trailing, 18)
            .padding(.top, 15.5)
            .padding(.bottom, 14)
            .background(isSelected && store.isSelecting ? Color.white.opacity(0.06) : .clear)
            .contentShape(Rectangle())
        }
        .contextMenu {
            if item.isRead {
                Button("Als ungelesen markieren", systemImage: "envelope.badge") {
                    store.markUnread([item.id])
                }
            } else {
                Button("Als gelesen markieren", systemImage: "envelope.open") {
                    store.markRead([item.id])
                }
            }
            Button("Archivieren", systemImage: "archivebox") {
                store.archive([item.id])
            }
        }
    }

    /// Document notes use the rounded note artwork; the other categories have no reference.
    @ViewBuilder private func categoryIcon(_ category: NotificationCategory) -> some View {
        let fallback = Image(systemName: category.symbolName)
            .font(.system(size: 20, weight: .regular))
        if category == .document {
            CatalogIcon(name: "files/file-02") { fallback }
        } else {
            fallback
        }
    }

    private var selectionActionBar: some View {
        let hasSelection = !store.activeSelectedIDs.isEmpty
        return HStack(spacing: 10) {
            selectionActionButton(title: "Gelesen", enabled: hasSelection) {
                store.markSelectedRead()
            }
            selectionActionButton(title: "Ungelesen", enabled: hasSelection) {
                store.markSelectedUnread()
            }
            selectionActionButton(title: "Archivieren", enabled: hasSelection) {
                store.archiveSelected()
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(Self.surfaceBackground)
    }

    private func selectionActionButton(title: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.reference(15, .medium))
                .lineLimit(1)
                .foregroundStyle(enabled ? Self.accentBlue : Self.accentBlue.opacity(0.35))
                .frame(maxWidth: .infinity)
                .frame(height: 38)
                .background(Self.pillBackground.opacity(enabled ? 1.0 : 0.6), in: Capsule())
        }
        .disabled(!enabled)
    }
}
