import SwiftUI

/// Category for in-app library notifications shown in `NotificationsSheetView`.
enum NotificationCategory: String, Codable, CaseIterable, Hashable {
    case sync
    case document
    case share
    case system

    var symbolName: String {
        switch self {
        case .sync: return "arrow.triangle.2.circlepath.icloud"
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

    init(
        id: String = UUID().uuidString,
        title: String,
        message: String,
        timestamp: Date = Date(),
        isRead: Bool = false,
        isArchived: Bool = false,
        category: NotificationCategory = .system
    ) {
        self.id = id
        self.title = title
        self.message = message
        self.timestamp = timestamp
        self.isRead = isRead
        self.isArchived = isArchived
        self.category = category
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

/// Goodnotes-parity `Benachrichtigungen` popover/sheet (`gn-0025`..`gn-0027`):
/// - Header with `Schließen` and `Auswählen` (toggles multi-select -> `Alle auswählen` / `Auswahl aufheben` and `Fertig`)
/// - Multi-select bottom action bar with `Gelesen`, `Ungelesen`, `Archivieren`
/// - Clean empty and populated states with unread indicator dots and German labels.
@MainActor struct NotificationsSheetView: View {
    @ObservedObject var store: NotificationStore
    @Environment(\.dismiss) private var dismiss
    var onClose: (() -> Void)?

    init(store: NotificationStore = .shared, onClose: (() -> Void)? = nil) {
        self.store = store
        self.onClose = onClose
    }

    private func close() {
        store.setSelecting(false)
        if let onClose {
            onClose()
        } else {
            dismiss()
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider().overlay(Theme.border)
            contentBody
            if store.isSelecting {
                Divider().overlay(Theme.border)
                selectionActionBar
            }
        }
        .frame(width: 360, height: 540)
        .foregroundStyle(.white)
        .background(Theme.popover)
        .presentationBackground(Theme.popover)
        .presentationCompactAdaptation(.popover)
        .preferredColorScheme(.dark)
        .buttonStyle(.solidPlain)
    }

    private var headerBar: some View {
        HStack(spacing: 12) {
            if store.isSelecting {
                Button(store.allActiveSelected ? "Auswahl aufheben" : "Alle auswählen") {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        store.toggleSelectAll()
                    }
                }
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Theme.accent)
            } else {
                Button { close() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(Theme.pill, in: Circle())
                }
                .accessibilityLabel("Schließen")
            }

            Spacer(minLength: 4)

            VStack(spacing: 1) {
                Text("Benachrichtigungen")
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
                if store.isSelecting {
                    Text("\(store.activeSelectedIDs.count) ausgewählt")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.secondary)
                } else if store.unreadCount > 0 {
                    Text("\(store.unreadCount) ungelesen")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.accent)
                }
            }

            Spacer(minLength: 4)

            if store.isSelecting {
                Button("Fertig") {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        store.toggleSelectionMode()
                    }
                }
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.accent)
            } else {
                Button("Auswählen") {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        store.toggleSelectionMode()
                    }
                }
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(store.activeItems.isEmpty ? Theme.secondary.opacity(0.5) : Theme.accent)
                .disabled(store.activeItems.isEmpty)
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 54)
    }

    @ViewBuilder
    private var contentBody: some View {
        if store.activeItems.isEmpty {
            VStack(spacing: 12) {
                Spacer()
                Image(systemName: "bell.slash")
                    .font(.system(size: 40, weight: .light))
                    .foregroundStyle(Theme.secondary)
                Text("Keine neuen Benachrichtigungen")
                    .font(.system(size: 15, weight: .semibold))
                Text("Hinweise zu Synchronisation, Dokumenten und Änderungen erscheinen hier.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 250)
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 20)
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(store.activeItems) { item in
                        notificationRow(item)
                        if item.id != store.activeItems.last?.id {
                            Divider().overlay(Theme.border).padding(.leading, 54)
                        }
                    }
                }
                .padding(.vertical, 6)
            }
            .scrollIndicators(.hidden)
        }
    }

    private func notificationRow(_ item: AppNotification) -> some View {
        let isSelected = store.selectedIDs.contains(item.id)
        return Button {
            if store.isSelecting {
                store.toggleSelect(item.id)
            } else {
                store.markItemRead(item.id)
            }
        } label: {
            HStack(alignment: .top, spacing: 12) {
                if store.isSelecting {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 20))
                        .foregroundStyle(isSelected ? Theme.accent : Theme.secondary)
                        .frame(width: 24, height: 34)
                } else {
                    ZStack(alignment: .topLeading) {
                        Image(systemName: item.category.symbolName)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(item.category.tintColor)
                            .frame(width: 32, height: 32)
                            .background(item.category.tintColor.opacity(0.16), in: RoundedRectangle(cornerRadius: 8))
                        if !item.isRead {
                            Circle()
                                .fill(Theme.accent)
                                .frame(width: 9, height: 9)
                                .overlay { Circle().stroke(Theme.popover, lineWidth: 1.5) }
                                .offset(x: -2, y: -2)
                                .accessibilityLabel("Ungelesen")
                        }
                    }
                    .frame(width: 34, height: 34)
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(item.title)
                            .font(.system(size: 14, weight: item.isRead ? .medium : .semibold))
                            .foregroundStyle(item.isRead ? .white.opacity(0.82) : .white)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        if !item.isRead && store.isSelecting {
                            Circle()
                                .fill(Theme.accent)
                                .frame(width: 7, height: 7)
                        }
                    }
                    Text(item.message)
                        .font(.system(size: 12.5))
                        .foregroundStyle(Theme.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(Theme.libraryDate.string(from: item.timestamp))
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.secondary.opacity(0.75))
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(isSelected && store.isSelecting ? Theme.selectedRow : .clear)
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

    private var selectionActionBar: some View {
        let hasSelection = !store.activeSelectedIDs.isEmpty
        return HStack(spacing: 8) {
            selectionActionButton(title: "Gelesen", symbol: "envelope.open", enabled: hasSelection) {
                store.markSelectedRead()
            }
            selectionActionButton(title: "Ungelesen", symbol: "envelope.badge", enabled: hasSelection) {
                store.markSelectedUnread()
            }
            selectionActionButton(title: "Archivieren", symbol: "archivebox", enabled: hasSelection) {
                store.archiveSelected()
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Theme.sidebar)
    }

    private func selectionActionButton(title: String, symbol: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 16, weight: .medium))
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(enabled ? Theme.accent : Theme.secondary.opacity(0.45))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background(enabled ? Theme.pill : Theme.pill.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
        }
        .disabled(!enabled)
    }
}
