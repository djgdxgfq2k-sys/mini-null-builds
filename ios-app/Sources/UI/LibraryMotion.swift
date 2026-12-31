import SwiftUI
import UIKit

/// Timings of the library and sheet motion, measured frame by frame on the original videos.
enum LibraryMotion {
    /// Folder push and back: the whole page surface slides by its own width.
    static let pushDuration: Double = 0.38
    /// The tapped cover grows from the grid to the page position.
    static let openDuration: Double = 0.36
    /// The cover is gone a little before it has stopped growing.
    static let coverFadeDuration: Double = 0.3
    /// The editor cross-fades into the library, without zoom.
    static let closeDuration: Double = 0.3
    /// Controls beside an open popover.
    static let dimmedOpacity: Double = 0.4

    static var push: Animation { Animation.timingCurve(0.22, 0.8, 0.24, 1, duration: pushDuration) }
    static var section: Animation { Animation.easeOut(duration: 0.28) }
    static var open: Animation { Animation.easeOut(duration: openDuration) }
    static var close: Animation { Animation.easeInOut(duration: closeDuration) }
    /// Items glide into new places after deleting, moving, sorting or filtering.
    static var reflow: Animation { SurfaceStyle.settle }
    /// Option rows and sections that open and close.
    static var expand: Animation { Animation.easeInOut(duration: 0.3) }
    /// Small swaps: previews, checkmarks, dimming.
    static var cross: Animation { Animation.easeInOut(duration: 0.2) }
    /// Full-screen overlays such as folder creation.
    static var overlay: Animation { Animation.easeInOut(duration: 0.3) }
    /// Menus grow out of their anchor with about 2 % overshoot.
    static var menuOpen: Animation { Animation.spring(response: 0.34, dampingFraction: 0.78) }
    static var menuFade: Animation { Animation.easeOut(duration: 0.2) }
    static var menuClose: Animation { Animation.easeIn(duration: 0.2) }
    static var pressIn: Animation { Animation.easeOut(duration: 0.08) }
    static var pressOut: Animation { Animation.easeOut(duration: 0.25) }

    /// Screenshot captures must not be caught in the middle of an animation.
    static let captureRun: Bool = ProcessInfo.processInfo.arguments.contains("--screenshot")

    /// Only grid thumbnails have matching artwork. A row icon (or an old cached
    /// grid frame) must never be stretched into a full notebook cover.
    static func canFly(listLayout: Bool, reduceMotion: Bool, capture: Bool = captureRun) -> Bool {
        !listLayout && !reduceMotion && !capture
    }

    /// The one place that respects Reduce Motion: movement becomes a short fade, captures get nothing.
    static func resolve(_ animation: Animation, reduceMotion: Bool, capture: Bool = captureRun) -> Animation? {
        if capture { return nil }
        return reduceMotion ? Animation.easeInOut(duration: 0.2) : animation
    }

    @MainActor static var reducesMotion: Bool { UIAccessibility.isReduceMotionEnabled }

    @MainActor static func animation(_ animation: Animation) -> Animation? {
        resolve(animation, reduceMotion: reducesMotion)
    }

    /// Scales and slides are replaced by a fade under Reduce Motion.
    @MainActor static func transition(_ transition: AnyTransition) -> AnyTransition {
        reducesMotion ? AnyTransition.opacity : transition
    }

    /// A menu drawn by the library itself: grows out of its anchor from 15 % and shrinks back into it.
    static func menuTransition(anchor: UnitPoint, reduceMotion: Bool) -> AnyTransition {
        if captureRun { return .identity }
        if reduceMotion { return .opacity }
        let scale = AnyTransition.scale(scale: 0.15, anchor: anchor)
        return .asymmetric(
            insertion: scale.animation(menuOpen).combined(with: AnyTransition.opacity.animation(menuFade)),
            removal: scale.combined(with: .opacity).animation(menuClose))
    }

    /// How far the large title has scrolled away: 0 at rest or pulled down, 1 when it is gone.
    static func titleProgress(minY: CGFloat) -> CGFloat {
        min(1, max(0, (-minY - 4) / 30))
    }

    /// `ScrollViewProxy.scrollTo` anchor that puts an item back `itemTop` points below the viewport's top.
    static func restoreAnchor(itemTop: CGFloat, itemHeight: CGFloat, viewport: CGFloat) -> CGFloat {
        let room = viewport - itemHeight
        guard room > 0 else { return 0 }
        return min(1, max(0, itemTop / room))
    }

    /// The frame the cover can grow from, or nil for a plain fade (never laid out, or scrolled away).
    static func coverSource(frame: CGRect?, visible: CGRect) -> CGRect? {
        guard let frame, !frame.isInfinite, !frame.isEmpty, !visible.isEmpty else { return nil }
        let overlap = visible.intersection(frame)
        guard !overlap.isNull, overlap.width > 1, overlap.height > 1 else { return nil }
        return frame
    }

    /// Where the cover ends: about the page's place in the editor, centred, with the cover's own shape.
    static func coverTarget(source: CGRect, screen: CGSize) -> CGRect {
        guard !source.isEmpty, !source.isInfinite, screen.width > 0, screen.height > 0 else { return .zero }
        let aspect = source.width / source.height
        let width = min(screen.width * 0.41, screen.height * 0.72 * aspect)
        let height = width / aspect
        return CGRect(x: (screen.width - width) / 2, y: (screen.height - height) / 2 + 10, width: width, height: height)
    }
}

/// A compact window uses a temporary drawer without changing the user's wide-window preference.
struct LibrarySidebarLayout: Equatable {
    let compact: Bool
    let docked: Bool
    let floating: Bool
    let panelWidth: CGFloat

    init(width: CGFloat, pinned: Bool, drawerOpen: Bool) {
        compact = width <= 800
        docked = !compact && pinned
        floating = compact && drawerOpen
        panelWidth = max(0, min(ReferenceLayout.sidebar, width - 40))
    }
}

/// How the library's page surface changes when the location changes.
enum LibraryPageMotion: Equatable {
    case push, back, fade

    var insertionEdge: Edge? {
        switch self {
        case .push: return .trailing
        case .back: return .leading
        case .fade: return nil
        }
    }

    var removalEdge: Edge? {
        switch self {
        case .push: return .leading
        case .back: return .trailing
        case .fade: return nil
        }
    }

    func transition(reduceMotion: Bool) -> AnyTransition {
        if LibraryMotion.captureRun { return .identity }
        if reduceMotion { return .opacity }
        if let insertion = insertionEdge, let removal = removalEdge {
            return .asymmetric(insertion: .move(edge: insertion), removal: .move(edge: removal))
        }
        // The old section is gone at once; only the new one fades in.
        return .asymmetric(insertion: .opacity, removal: AnyTransition.opacity.animation(.linear(duration: 0.01)))
    }
}

/// The library's controls; the one whose popover is open stays bright, the others dim.
enum LibraryControl: Equatable {
    case filter, new, layout, sync, search, notifications, profile, back, item

    func isDimmed(open: LibraryControl?) -> Bool {
        guard let open else { return false }
        return open != self
    }
}

extension View {
    func libraryDimmed(_ control: LibraryControl, open: LibraryControl?) -> some View {
        let dimmed: Bool = control.isDimmed(open: open)
        return opacity(dimmed ? LibraryMotion.dimmedOpacity : 1)
            .animation(LibraryMotion.captureRun ? nil : LibraryMotion.cross, value: dimmed)
    }

    /// Remembers where this view is on screen, without any state that would lay the grid out again.
    func libraryFrame(_ key: String) -> some View {
        onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .global)
        } action: { rect in
            LibraryOpening.shared.record(key, rect)
        }
    }
}

/// The picture that grows while a document opens.
struct LibraryOpeningCover: Identifiable, Equatable {
    let id = UUID()
    let itemID: String
    let source: CGRect
    let image: UIImage
    var closing = false
    static func == (lhs: LibraryOpeningCover, rhs: LibraryOpeningCover) -> Bool { lhs.id == rhs.id }
}

/// Hands the tapped cover from the library to the root view. Frames are plain storage on purpose:
/// they change while scrolling and must not redraw anything.
@MainActor final class LibraryOpening: ObservableObject {
    static let shared = LibraryOpening()
    @Published private(set) var cover: LibraryOpeningCover?
    private var frames: [String: CGRect] = [:]
    private var origin: (item: String, key: String, image: UIImage)?
    private let dragPrefix = UUID().uuidString + "/"
    func dragToken(_ id: String) -> String { dragPrefix + id }
    func draggedID(_ token: String) -> String? {
        guard token.hasPrefix(dragPrefix), token.count > dragPrefix.count else { return nil }
        return String(token.dropFirst(dragPrefix.count))
    }
    func forget() { origin = nil; cover = nil }

    func close(_ item: String?, visible: CGRect) {
        let saved = origin
        forget()
        guard let saved, saved.item == item,
              let source = LibraryMotion.coverSource(frame: frames[saved.key], visible: visible) else { return }
        let next = LibraryOpeningCover(itemID: saved.item, source: source, image: saved.image, closing: true)
        cover = next
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            self?.end(next.id)
        }
    }

    func record(_ key: String, _ rect: CGRect) { frames[key] = rect }

    func frame(_ key: String) -> CGRect? { frames[key] }

    /// Returns false when there is nothing to grow from; opening is then a plain fade.
    @discardableResult func begin(itemID: String, sourceKey: String, image: UIImage?, visible: CGRect) -> Bool {
        forget()
        guard let image, let source = LibraryMotion.coverSource(frame: frames[sourceKey], visible: visible) else { return false }
        origin = (itemID, sourceKey, image)
        let next = LibraryOpeningCover(itemID: itemID, source: source, image: image)
        cover = next
        // The cover view takes itself away; this also does it if that view never gets to run.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            self?.end(next.id)
        }
        return true
    }

    func end(_ id: UUID? = nil) {
        if id == nil || cover?.id == id { cover = nil }
    }
}

/// Grows and fades the cover over the editor. Only scale and offset change per frame, so neither the
/// editor nor the library is laid out again.
struct LibraryOpeningCoverView: View {
    let cover: LibraryOpeningCover
    @State private var grown: Bool
    init(cover: LibraryOpeningCover) {
        self.cover = cover
        _grown = State(initialValue: cover.closing)
    }

    var body: some View {
        GeometryReader { proxy in
            let origin: CGPoint = proxy.frame(in: .global).origin
            let target: CGRect = LibraryMotion.coverTarget(source: cover.source, screen: proxy.size)
            let startScale: CGFloat = target.width > 0 ? cover.source.width / target.width : 1
            let start = CGPoint(x: cover.source.midX - origin.x, y: cover.source.midY - origin.y)
            let end = CGPoint(x: target.midX, y: target.midY)
            Image(uiImage: cover.image).resizable().scaledToFill()
                .frame(width: target.width, height: target.height)
                .clipShape(RoundedRectangle(cornerRadius: startScale > 0 ? 3 / startScale : 3))
                .scaleEffect(grown ? 1 : startScale)
                .position(grown ? end : start)
                // Scope the fade to opacity so the shorter curve never drives the zoom.
                .animation(.linear(duration: LibraryMotion.coverFadeDuration)) { content in
                    content.opacity(grown ? 0 : 1)
                }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            withAnimation(cover.closing ? LibraryMotion.close : LibraryMotion.open, completionCriteria: .removed) {
                grown = !cover.closing
            } completion: {
                LibraryOpening.shared.end(cover.id)
            }
        }
    }
}

/// A new folder shrinking from the creation screen into its place in the grid.
struct LibraryFolderFlight: Identifiable, Equatable {
    let id: String
    let color: String
    let symbol: String?
    let from: CGRect
    let to: CGRect
}

struct LibraryFolderFlightView: View {
    let flight: LibraryFolderFlight
    let done: () -> Void
    @State private var landed = false

    var body: some View {
        GeometryReader { proxy in
            let origin: CGPoint = proxy.frame(in: .global).origin
            let rect: CGRect = landed ? flight.to : flight.from
            FolderArtwork(color: flight.color, symbol: flight.symbol).frame(width: 160.5, height: 140).frame(width: 144, height: 124, alignment: .top)
                .scaleEffect(rect.width / 144)
                .position(x: rect.midX - origin.x, y: rect.midY - origin.y)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            withAnimation(LibraryMotion.reflow, completionCriteria: .removed) {
                landed = true
            } completion: {
                done()
            }
        }
    }
}
