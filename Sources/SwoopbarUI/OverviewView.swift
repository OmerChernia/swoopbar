import AppKit
import SwiftUI
import SwoopbarCore

public struct GroupModel: Identifiable, Equatable {
    public let id: String
    public let name: String
    public let icon: NSImage
    public let count: Int
    /// True when every window is minimised or hidden.
    public let isDimmed: Bool
    public init(id: String, name: String, icon: NSImage, count: Int, isDimmed: Bool = false) {
        self.id = id; self.name = name; self.icon = icon; self.count = count; self.isDimmed = isDimmed
    }
}

public struct WindowItem: Identifiable, Equatable {
    public let id: Int
    public let title: String
    public let isMinimized: Bool
    public init(id: Int, title: String, isMinimized: Bool) { self.id = id; self.title = title; self.isMinimized = isMinimized }
}

/// A display without the pointer, shown as a group of its own.
public struct DisplayModel: Identifiable, Equatable {
    public let id: String
    public let name: String
    public var tiles: [TileModel]
    public let current: Int
    public let groups: [GroupModel]
    public init(id: String, name: String, tiles: [TileModel], current: Int, groups: [GroupModel]) {
        self.id = id; self.name = name; self.tiles = tiles; self.current = current; self.groups = groups
    }
}

public final class OverviewModel: ObservableObject {
    public enum WindowList: Equatable { case loading, needsPermission, items([WindowItem]) }

    @Published public var tiles: [TileModel] = []
    @Published public var current = 0
    @Published public var groups: [GroupModel] = []
    /// The name of this display, only when there are others.
    @Published public var displayName: String?
    @Published public var others: [DisplayModel] = []
    /// Where their part begins, from the top of the panel. Nothing can be dropped there.
    var othersTop: CGFloat = .infinity
    /// Display, app, and whether its window is on the desktop there.
    public var onElsewhere: (String, String, Bool) -> Void = { _, _, _ in }
    func goElsewhere(_ t: Target) {
        guard case .elsewhere(let display, let app, let onDesktop) = t, working == nil, !isBusy, carry == nil else { return }
        if paletteTile != nil { paletteTile = nil } else { onElsewhere(display, app, onDesktop) }
    }
    @Published public var screenWidth: CGFloat = 2560
    @Published public var tintOpacity = 0.375
    @Published public var visible = false
    /// Tile whose colour palette is open.
    @Published public var paletteTile: String?
    @Published public var expandedGroup: String?
    /// What the pointer is on: a click goes there.
    @Published public var hovered: Target?
    @Published public var pressed: Target?
    private var unhover: DispatchWorkItem?
    /// Leaving takes effect a moment later, so that nothing blinks while the pointer crosses the gap to the next item.
    func hover(_ t: Target, _ on: Bool) {
        if on {
            unhover?.cancel(); unhover = nil
            if hovered != t { hovered = t }
        } else if hovered == t {
            unhover?.cancel()
            let work = DispatchWorkItem { [weak self] in if self?.hovered == t { self?.hovered = nil } }
            unhover = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: work)
        }
    }
    public enum Target: Equatable { case tile(String), part(tile: String, app: String), group(String), window(Int), elsewhere(display: String, app: String, onDesktop: Bool) }
    @Published public var windowList: WindowList = .loading

    /// An app or one of its windows on the way from below to the top row.
    public struct Carry: Equatable {
        public let id: String
        public let window: Int?
        let origin: CGPoint
        var point: CGPoint          // x from the middle of the panel, y from its top
        /// The gap it was dropped in, while the window becomes full screen.
        public internal(set) var landed: Int?
        var returning = false
        /// The open gap in the top row.
        var gap: Int?
    }
    @Published public internal(set) var carry: Carry?
    public struct Notice: Equatable {
        public let text: String
        public let offersPermission: Bool
        public init(_ text: String, offersPermission: Bool = false) { self.text = text; self.offersPermission = offersPermission }
    }
    @Published public internal(set) var notice: Notice?
    /// True while a window becomes full screen: the overview stays, whatever has the keyboard.
    public var isBusy: Bool { carry?.landed != nil || isTravelling }
    /// True while the desktop comes up behind the overview, for its list of windows.
    public var isTravelling = false
    public enum WindowAction { case close, minimize }
    /// The window that is being closed, minimised or taken out of full screen.
    @Published public var working: Target?
    public var onAction: (WindowAction, Target) -> Void = { _, _ in }
    /// A tile was dragged down, out of full screen.
    public var onLower: (String) -> Void = { _ in }
    /// On its way out of full screen; already shown below, where it was dropped.
    @Published public internal(set) var lowered: String?
    // MARK: Two apps side by side

    /// The half of a tile where the dragged app would land: the one under the pointer.
    public struct Join: Equatable {
        public let tile: String, side: PairSide, icon: NSImage?
        public init(tile: String, side: PairSide, icon: NSImage?) { self.tile = tile; self.side = side; self.icon = icon }
    }
    @Published public internal(set) var join: Join?
    private var aimed: Join?, armed: DispatchWorkItem?
    /// The tiles that the dragged app can join. Asked once for each drag.
    public var joinable: (String) -> Set<String> = { _ in [] }
    private(set) var targets: Set<String> = []
    /// Whether this Mac can join at all.
    @Published public var offersJoining = false
    /// What was dragged, with its window if one of the open list was, then the tile it was dropped on and the half.
    public var onJoin: (String, Int?, String, PairSide) -> Void = { _, _, _, _ in }
    public var onSplit: (String) -> Void = { _ in }
    func beginDrag(_ id: String) { targets = joinable(id) }
    func aim(_ id: String, _ icon: NSImage?, at p: CGPoint) {
        let width = StripLayout.tileWidth(count: tiles.count, screenWidth: screenWidth)
        guard p.y > Self.top, p.y < Self.top + width + StripLayout.padding * 2,
              let i = JoinAim.target(x: p.x, count: tiles.count, tile: width, gap: StripLayout.gap), targets.contains(tiles[i].id) else { aim(at: nil); return }
        aim(at: Join(tile: tiles[i].id, side: side(p.x, i, slots: tiles.count, i, width), icon: icon))
    }
    private func side(_ x: CGFloat, _ slot: Int, slots: Int, _ tile: Int, _ width: CGFloat) -> PairSide {
        JoinAim.side(x: x, tile: slot, slots: slots, tile: width, gap: StripLayout.gap, last: aimed?.tile == tiles[tile].id ? aimed?.side : nil)
    }
    private func aim(at new: Join?) {
        guard new != aimed else { return }
        let sameTile = new != nil && new?.tile == aimed?.tile
        aimed = new
        // The other half of the same tile: at once if the mark is there, otherwise the wait goes on.
        if sameTile { if join != nil { join = new }; return }
        armed?.cancel(); armed = nil
        if join != nil { join = nil }
        guard let new else { return }
        let work = DispatchWorkItem { [weak self] in if let now = self?.aimed, now.tile == new.tile { self?.join = now } }
        armed = work
        DispatchQueue.main.asyncAfter(deadline: .now() + JoinAim.dwell, execute: work)
    }
    /// For the samples.
    public func showJoin(_ j: Join) { join = j }
    /// The end of a drag. nil if it was not over the middle of a tile.
    func takeAim() -> Join? {
        armed?.cancel(); armed = nil; aimed = nil
        defer { join = nil }
        return join
    }
    /// The tiles that macOS is joining or splitting right now. The overview is opaque meanwhile, because Mission Control works behind it.
    @Published public internal(set) var merging: Set<String> = []
    /// Stays until `finishWorking` or the next notice.
    public func startMerging(_ ids: [String], _ text: String) {
        hovered = nil; pressed = nil; paletteTile = nil; expandedGroup = nil
        merging = Set(ids); working = ids.first.map(Target.tile); isTravelling = true
        notice = .init(text)
        isCovered = true
    }
    /// Shows the end of it at once: one tile for both, in the place of the one below the pointer. `finishWorking` and the next reading
    /// of the windows show how it really went.
    public func startJoining(_ id: String, to tile: String, _ side: PairSide, _ text: String) {
        guard let there = tiles.first(where: { $0.id == tile }), let pair = TileID.of([id, tile]) else { return }
        func part(_ t: TileModel) -> TileModel.Part { .init(id: t.id, name: t.name, icon: t.icon, tint: t.tint, picture: t.picture) }
        let own = tiles.first { $0.id == id } ?? groups.first { $0.id == id }.map { TileModel(id: $0.id, name: $0.name, icon: $0.icon, tint: RGB(0.5, 0.5, 0.5)) }
        guard let own else { return }
        let marked = tiles.indices.contains(current) ? tiles[current].id : nil
        startMerging([pair], text)
        comer = side
        comesFromBelow = !tiles.contains { $0.id == id }
        carry = nil
        tiles = tiles.filter { $0.id != id }.map { $0.id == tile ? TileModel(pair: pair, side == .left ? [part(own), part(there)] : [part(there), part(own)]) : $0 }
        current = tiles.firstIndex { $0.id == marked } ?? tiles.firstIndex { $0.id == pair } ?? 0
    }
    /// Measured: a join takes some four seconds, two more if the app has to become full screen first, and a split two or three.
    var mergeSeconds: Double { comer == nil ? 2.6 : comesFromBelow ? 6.2 : 4.2 }
    private var comesFromBelow = false
    /// The half that slides in. nil while a pair is being split.
    private(set) var comer: PairSide?
    /// Nothing of what macOS does behind the overview may show through.
    @Published public private(set) var isCovered = false { didSet { if isCovered, !oldValue { backdrop = tiles.indices.contains(current) ? tiles[current] : nil } } }
    private(set) var backdrop: TileModel?
    public func cover() { isCovered = true }
    public func uncover() { isCovered = false }

    /// Moves a tile to the lower row at once. The next real reading of the windows confirms it or puts it back.
    public func lower(_ tile: TileModel) {
        let marked = tiles.indices.contains(current) ? tiles[current].id : nil
        withAnimation(.snappy(duration: 0.18)) {
            lowered = tile.id; working = .group(tile.id)
            tiles.removeAll { $0.id == tile.id }
            current = tiles.firstIndex { $0.id == marked } ?? 0
            let apps = tile.parts.isEmpty ? [(tile.id, tile.name, tile.icon)] : tile.parts.map { ($0.id, $0.name, $0.icon) }
            let new = apps.map { id, name, icon in GroupModel(id: id, name: name, icon: icon, count: (groups.first { $0.id == id }?.count ?? 0) + 1) }
            groups.removeAll { g in new.contains { $0.id == g.id } }
            groups.insert(contentsOf: new, at: 0)
        }
    }
    func isLowered(_ app: String) -> Bool { lowered.map { TileID.apps($0).contains(app) } ?? false }
    func isWorking(onTile id: String) -> Bool {
        if !merging.isEmpty { return !merging.contains(id) }
        if case .part(id, _) = working { return true }
        return working == .tile(id)
    }
    public func finishWorking() { working = nil; lowered = nil; merging = []; comer = nil; _ = takeAim() }
    func act(_ a: WindowAction, _ t: Target) {
        guard working == nil, !isBusy, t != .tile(AppID.desktop) else { return }
        if case .elsewhere = t { return }
        paletteTile = nil; notice = nil
        onAction(a, t)
    }
    /// Below this a dragged tile leaves the row.
    var lowerEdge: CGFloat { Self.top + tileWidth + StripLayout.padding * 2 + 20 }

    /// The row must not change under the hand.
    public internal(set) var isReordering = false
    public var isFrozen: Bool { carry != nil || isReordering || pressed != nil || working != nil }

    static let top: CGFloat = 60
    var tileWidth: CGFloat { StripLayout.tileWidth(count: tiles.count + (gap == nil ? 0 : 1), screenWidth: screenWidth) }
    /// Where the carried app would land, or nil while it is not over the top row.
    public var gap: Int? {
        guard let carry, !carry.returning else { return nil }
        return carry.landed ?? carry.gap
    }
    /// The gap, and the tile it could join, for a point over the row as it is drawn now. nil away from the row.
    private func reach(_ p: CGPoint, joins: Bool) -> (gap: Int?, target: Int?)? {
        let width = tileWidth, slots = tiles.count + (gap == nil ? 0 : 1)
        guard p.y > Self.top - 40, p.y < Self.top + width + StripLayout.padding * 2 + 30,
              abs(p.x) < StripLayout.stripWidth(count: tiles.count + 1, tile: width) / 2 + 40 else { return nil }
        let r = JoinAim.gap(x: p.x, count: tiles.count, tile: width, gap: StripLayout.gap, open: gap) { joins && targets.contains(tiles[$0].id) }
        if joins {
            aim(at: r.target.map { i in
                Join(tile: tiles[i].id, side: side(p.x, gap.map { i >= $0 ? i + 1 : i } ?? i, slots: slots, i, width), icon: groups.first { $0.id == carry?.id }?.icon)
            })
        }
        return r
    }
    private func center(ofGap i: Int) -> CGPoint {
        let pitch = tileWidth + StripLayout.gap
        return CGPoint(x: (CGFloat(i) - CGFloat(tiles.count) / 2) * pitch, y: Self.top + StripLayout.padding + tileWidth / 2)
    }

    func drag(_ id: String, window: Int?, _ d: MouseArea.Drag, ended: Bool) {
        guard carry?.landed == nil, carry?.returning != true else { return }
        paletteTile = nil; notice = nil; hovered = nil
        if carry == nil { beginDrag(id) }
        let open = carry?.gap
        carry = Carry(id: id, window: window, origin: d.start, point: d.point, gap: open)
        if let r = reach(d.point, joins: true) { carry?.gap = r.gap } else { aim(at: nil); carry?.gap = nil }
        guard ended else { return }
        if let join = takeAim() { onJoin(id, window, join.tile, join.side); return }
        // Dropped on a tile before the mark appeared: beside it.
        if gap == nil { carry?.gap = reach(d.point, joins: false)?.gap }
        guard let gap else { carryBack(); return }
        withAnimation(.snappy(duration: 0.18)) {
            carry?.landed = gap
            carry?.point = center(ofGap: gap)
        }
        onFullScreen(id, window, gap)
    }
    /// It is full screen, and its real tile takes the place.
    public func land() { carry = nil }
    /// The app goes back down; nothing was changed.
    public func carryBack(_ notice: Notice? = nil) {
        self.notice = notice
        if let notice, !notice.offersPermission {
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in if self?.notice == notice { self?.notice = nil } }
        }
        guard carry != nil else { return }
        withAnimation(.snappy(duration: 0.25)) {
            carry?.landed = nil
            carry?.returning = true
            if let origin = carry?.origin { carry?.point = origin }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.26) { [weak self] in if self?.carry?.returning == true { self?.carry = nil } }
    }

    /// Dropped from below on the top row: app, window of the open list if one was dragged, and the gap.
    public var onFullScreen: (String, Int?, Int) -> Void = { _, _, _ in }
    public var chosenColor: (String) -> Palette? = { _ in nil }
    public var onTile: (String) -> Void = { _ in }
    public var onReorder: ([String]) -> Void = { _ in }
    public var onColor: (String, Palette?) -> Void = { _, _ in }
    public var onGroup: (String) -> Void = { _ in }
    public var onActivateGroup: (String) -> Void = { _ in }
    public var onWindow: (Int) -> Void = { _ in }
    public var onAskPermission: () -> Void = {}
    public var onClose: (String) -> Void = { _ in }
    public init() {}
}

public struct OverviewView: View {
    @ObservedObject var model: OverviewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isSampleRendering) private var sample
    @State private var dragged: String?
    @State private var dragDistance: CGFloat = 0
    @State private var dragX: CGFloat = 0           // of the pointer, from the middle of the row
    @State private var dragDown: CGFloat = 0
    @State private var lowering = false
    @State private var half: String?          // the app of a pair under the pointer

    public init(model: OverviewModel) { self.model = model }

    public var body: some View {
        ZStack(alignment: .top) {
            ZStack {
                if !sample { BehindWindowBlur() }
                Color.black.opacity(0.35)
                backdrop.opacity(model.isCovered ? 1 : 0).animation(.easeInOut(duration: 0.18), value: model.isCovered)
            }
            .contentShape(Rectangle())
            .onTapGesture { if model.paletteTile != nil { model.paletteTile = nil } else { model.onClose("click outside") } }

            VStack(spacing: 34) {
                strip
                    .overlay(alignment: .topLeading) { palette }
                    .zIndex(1)
                hint
                Group {
                    if !model.groups.isEmpty { windows }
                    if !model.others.isEmpty { others }
                }
                .opacity(model.merging.isEmpty ? 1 : 0.35)
            }
            .padding(.top, OverviewModel.top)
            if let name = model.displayName { label(name).padding(.top, OverviewModel.top - 26) }
            floating
            carried
        }
        .coordinateSpace(name: "overview")
        .opacity(model.visible ? 1 : 0)
        .animation(.easeOut(duration: reduceMotion ? 0.08 : model.visible ? 0.16 : 0.09), value: model.visible)
        .environment(\.layoutDirection, .leftToRight)
    }

    /// Opaque, and much like what shows through otherwise: the window in use, blurred and dark. Without a picture, its colour.
    private var backdrop: some View {
        Color(white: 0.09).overlay {
            if let t = model.backdrop {
                if let p = t.picture ?? t.parts.first?.picture { Image(nsImage: p).resizable().aspectRatio(contentMode: .fill).blur(radius: 40, opaque: true).opacity(0.24) }
                else { LinearGradient(colors: [Color(t.tint).opacity(0.3), Color(t.tint).opacity(0.08)], startPoint: .top, endPoint: .bottom) }
            }
        }
        .clipped()
    }

    @ViewBuilder private var hint: some View {
        if let n = model.notice {
            HStack(spacing: 12) {
                Text(n.text).font(.system(size: 15, weight: .medium)).foregroundStyle(.white)
                if n.offersPermission { Button("Allow…") { model.onAskPermission() }.buttonStyle(.borderedProminent) }
            }
                .frame(height: 16)
        } else {
            Text(model.offersJoining
                 ? "Drag sideways to reorder, up for full screen, down to leave it, or onto another app to share the screen. Right-click to change the colour."
                 : "Drag sideways to reorder, up for full screen, down to leave it. Right-click to change the colour.")
                .font(.system(size: 13)).foregroundStyle(.white.opacity(0.65)).frame(height: 16)
        }
    }

    /// The app under the pointer while it is carried up.
    @ViewBuilder private var carried: some View {
        if let c = model.carry, let g = model.groups.first(where: { $0.id == c.id }) {
            let w = c.landed == nil ? min(120, model.tileWidth) : model.tileWidth
            TileView(tile: TileModel(id: g.id, name: g.name, icon: g.icon, tint: RGB(0.5, 0.5, 0.5)), width: w, highlighted: model.gap != nil && model.join == nil, tintOpacity: 0.5)
                .background(RoundedRectangle(cornerRadius: w * 0.15, style: .continuous).fill(Color(white: 0.16)))
                .scaleEffect(model.join == nil ? 1 : 0.65)
                .shadow(color: .black.opacity(0.4), radius: 14, y: 8)
                .opacity(c.returning ? 0.5 : 1)
                .offset(x: c.point.x, y: c.point.y - w / 2 + (model.join == nil ? 0 : model.tileWidth * 0.62))
                .animation(reduceMotion ? nil : .snappy(duration: 0.16), value: model.join)
                .allowsHitTesting(false)
        }
    }
    private func isCarried(_ id: String, window: Int? = nil) -> Bool { model.carry?.id == id && model.carry?.window == window }

    // MARK: Tiles

    private var pitch: CGFloat { model.tileWidth + StripLayout.gap }

    private var strip: some View {
        HStack(spacing: StripLayout.gap) {
            ForEach(Array(model.tiles.enumerated()), id: \.element.id) { i, tile in
                TileView(tile: tile, width: model.tileWidth, isCurrent: i == model.current, highlighted: isHighlighted(tile.id), tintOpacity: model.tintOpacity,
                         pressed: model.pressed == .tile(tile.id) && dragged == nil)
                    .opacity(model.merging.contains(tile.id) ? 0 : model.isWorking(onTile: tile.id) ? 0.35 : 1)
                    .overlay { if model.merging.contains(tile.id) { MergingTile(tile: tile, width: model.tileWidth, comer: model.comer, seconds: model.mergeSeconds) } }
                    .opacity(dragged == tile.id ? 0 : 1).animation(nil, value: dragged)      // `floating` is drawn instead
                    .overlay { if let j = model.join, j.tile == tile.id { landing(j) } }
                    .overlay(MouseArea(
                        onHover: { hover(.tile(tile.id), $0) },
                        onMove: { x in if !tile.parts.isEmpty { let app = tile.parts[x < 0.5 ? 0 : 1].id; if half != app { half = app } } },
                        onPress: { model.pressed = $0 ? .tile(tile.id) : nil },
                        onClick: { if model.paletteTile != nil { model.paletteTile = nil } else { model.onTile(tile.id) } },
                        onRightClick: { model.paletteTile = model.paletteTile == tile.id ? nil : tile.id },
                        onWheelClick: { model.act(.close, tile.parts.isEmpty ? .tile(tile.id) : .part(tile: tile.id, app: tile.parts[$0 < 0.5 ? 0 : 1].id)) },
                        onDrag: { drag(tile.id, $0, ended: $1) }, dragsAnyWay: true))
                    .overlay(alignment: .topLeading) { buttons(tile) }
                    .padding(.leading, model.gap == i ? pitch : 0)
                    .padding(.trailing, model.gap == model.tiles.count && i == model.tiles.count - 1 ? pitch : 0)
                    .offset(x: offset(i, tile.id), y: dragged == tile.id ? dragDown : 0)
                    .animation(reduceMotion || dragged == tile.id ? nil : .snappy(duration: 0.18), value: dropIndex)
                    .accessibilityAction { model.onTile(tile.id) }
                    .transition(model.lowered == nil && model.merging.isEmpty ? .opacity : .identity)      // it is already where it goes
            }
        }
        .padding(StripLayout.padding)
        .glass(30)
        .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: model.gap)
    }
    /// The dragged tile, over everything. Within the row `zIndex` does not bring it to the front, because each tile holds an AppKit view.
    @ViewBuilder private var floating: some View {
        if let id = dragged, let i = model.tiles.firstIndex(where: { $0.id == id }) {
            let shape = RoundedRectangle(cornerRadius: model.tileWidth * 0.15, style: .continuous)
            TileView(tile: model.tiles[i], width: model.tileWidth, isCurrent: i == model.current, highlighted: false, tintOpacity: model.tintOpacity)
                .background(shape.fill(Color(white: 0.16)).shadow(color: .black.opacity(0.45), radius: 10, y: 4))       // nothing shows through
                .opacity(lowering ? 0.8 : 1)
                // Small and below the pointer, so that the half can be seen.
                .scaleEffect(model.join != nil ? 0.5 : 1)
                .offset(x: (CGFloat(i) - CGFloat(model.tiles.count - 1) / 2) * pitch + dragDistance, y: OverviewModel.top + StripLayout.padding + dragDown + (model.join == nil ? 0 : model.tileWidth * 0.6))
                .animation(reduceMotion ? nil : .snappy(duration: 0.16), value: model.join)
                .allowsHitTesting(false).accessibilityHidden(true)
                .transition(.identity)
        }
    }

    /// The half that a drop would fill, with the app that comes.
    private func landing(_ j: OverviewModel.Join) -> some View {
        let w = model.tileWidth, half = RoundedRectangle(cornerRadius: w * 0.1, style: .continuous)
        return half.fill(Color.stripBlue.opacity(0.82))
            .overlay(half.strokeBorder(.white.opacity(0.9), lineWidth: 2))
            .overlay { if let i = j.icon { Image(nsImage: i).resizable().interpolation(.high).scaledToFit().frame(width: w * 0.34) } }
            .padding(w * 0.035)
            .frame(width: w / 2, height: w)
            .frame(width: w, alignment: j.side == .left ? .leading : .trailing)
            .allowsHitTesting(false)
    }

    /// The blue frame is only where the pointer is. The current app has its own mark.
    private func isHighlighted(_ id: String) -> Bool {
        dragged == nil && model.carry == nil && model.working == nil && model.hovered == .tile(id)
    }
    private func hover(_ t: OverviewModel.Target, _ on: Bool) { model.hover(t, on) }

    /// A pair has them for the half under the pointer, and one below that gives each app its own screen.
    @ViewBuilder private func buttons(_ tile: TileModel) -> some View {
        if tile.parts.isEmpty {
            if tile.id != AppID.desktop, model.tileWidth > 70 { controls(.tile(tile.id)).padding(8) }
        } else if model.tileWidth > 116 {
            let w = model.tileWidth, p = tile.parts.first { $0.id == half } ?? tile.parts[0]
            ZStack(alignment: .topLeading) {
                controls(.part(tile: tile.id, app: p.id), over: .tile(tile.id)).padding(8).offset(x: p.id == tile.parts[0].id ? 0 : w / 2)
                if showsControls(.tile(tile.id)) { split(tile.id).frame(width: w).padding(.top, w - 31) }
            }
        }
    }
    private func split(_ id: String) -> some View {
        let run = { model.notice = nil; model.onSplit(id) }
        return Label("Split", systemImage: "rectangle.split.2x1").font(.system(size: 13, weight: .semibold)).foregroundStyle(.black.opacity(0.8))
            .frame(width: 84, height: 26)
            .background(Capsule().fill(.white.opacity(0.95)).shadow(color: .black.opacity(0.4), radius: 3, y: 1))
            .overlay(MouseArea(onClick: run))
            .accessibilityElement(children: .ignore).accessibilityLabel("Give each app its own screen").accessibilityAddTraits(.isButton).accessibilityAction(.default, run)
    }
    private func showsControls(_ t: OverviewModel.Target) -> Bool { model.hovered == t && dragged == nil && model.carry == nil && model.working == nil }
    /// Close and minimise, like the buttons of a Mac window. Only while the pointer is on the item.
    @ViewBuilder private func controls(_ t: OverviewModel.Target, over: OverviewModel.Target? = nil, minimize: Bool = true) -> some View {
        if showsControls(over ?? t) {
            HStack(spacing: 6) {
                control(Color(red: 1, green: 0.37, blue: 0.34), "xmark", "Close window") { model.act(.close, t) }
                if minimize { control(Color(red: 1, green: 0.74, blue: 0.18), "minus", "Minimise window") { model.act(.minimize, t) } }
            }
            .environment(\.layoutDirection, .leftToRight)
        }
    }
    private func control(_ color: Color, _ symbol: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Circle().fill(color)
            .overlay(Image(systemName: symbol).font(.system(size: 10, weight: .heavy)).foregroundStyle(.black.opacity(0.65)))
            .overlay(Circle().strokeBorder(.black.opacity(0.2)))
            .frame(width: 20, height: 20)
            .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
            .overlay(MouseArea(onClick: action))
            .accessibilityLabel(label).accessibilityAddTraits(.isButton).accessibilityAction(.default, action)
    }

    /// Where the dragged tile would land. It passes a tile it can join only at the far edge, so that this one stays under the pointer.
    private var dropIndex: Int? {
        guard !lowering, model.join == nil, let id = dragged, let from = model.tiles.firstIndex(where: { $0.id == id }) else { return nil }
        return landing(from, joins: true)
    }
    private func landing(_ from: Int, joins: Bool) -> Int {
        JoinAim.landing(x: dragX, from: from, count: model.tiles.count, tile: model.tileWidth, gap: StripLayout.gap) { joins && model.targets.contains(model.tiles[$0].id) }
    }
    private func offset(_ i: Int, _ id: String) -> CGFloat {
        if id == dragged { return dragDistance }
        guard let dragged, let to = dropIndex, let from = model.tiles.firstIndex(where: { $0.id == dragged }) else { return 0 }
        if from < i && i <= to { return -pitch }
        if to <= i && i < from { return pitch }
        return 0
    }
    private func drag(_ id: String, _ d: MouseArea.Drag, ended: Bool) {
        guard model.working == nil, !model.isBusy else { return }
        model.paletteTile = nil
        if dragged != id, !ended || !model.isReordering { model.beginDrag(id) }
        model.isReordering = !ended
        dragX = d.point.x
        let distance = d.point.x - d.start.x, over = !model.others.isEmpty && d.point.y >= model.othersTop, down = d.point.y > model.lowerEdge && !over
        model.aim(id, model.tiles.first { $0.id == id }?.icon, at: down || over ? CGPoint(x: 0, y: -1) : d.point)
        let join = ended ? model.takeAim() : nil
        if let join {
            // Straight into the shared tile, in one step: nothing flies back to its old place.
            dragged = nil; dragDistance = 0; dragDown = 0; lowering = false
            model.onJoin(id, nil, join.tile, join.side)
            return
        }
        guard ended else { dragged = id; dragDistance = distance; dragDown = max(0, d.point.y - d.start.y); lowering = down; return }
        if down, id != AppID.desktop { model.notice = nil; model.onLower(id) }
        // Accepted: it is in the lower row by now. Otherwise it goes back to its place.
        let flyBack = (down || over) && model.lowered != id && !reduceMotion
        withAnimation(flyBack ? .snappy(duration: 0.2) : nil) { dragged = nil; dragDistance = 0; dragDown = 0; lowering = false }
        if over, id != AppID.desktop { model.carryBack(.init("Apps can only be moved or joined on the same display.")) }
        if down || over { return }
        guard let from = model.tiles.firstIndex(where: { $0.id == id }) else { return }
        // Dropped before the mark appeared: the old meaning, by the middle of the tile.
        var ids = model.tiles.map(\.id)
        ids.insert(ids.remove(at: from), at: landing(from, joins: false))
        if ids != model.tiles.map(\.id) { model.onReorder(ids) }
    }

    // MARK: Colours

    private static let paletteWidth: CGFloat = 188

    @ViewBuilder private var palette: some View {
        if let id = model.paletteTile, let i = model.tiles.firstIndex(where: { $0.id == id }) {
            let stripWidth = StripLayout.stripWidth(count: model.tiles.count, tile: model.tileWidth)
            let center = StripLayout.padding + CGFloat(i) * pitch + model.tileWidth / 2
            let x = min(max(0, center - Self.paletteWidth / 2), max(0, stripWidth - Self.paletteWidth))
            PaletteView(selected: model.chosenColor(id)) { model.onColor(id, $0); model.paletteTile = nil }
                .frame(width: Self.paletteWidth)
                .offset(x: x, y: model.tileWidth + StripLayout.padding * 2 + 8)
        }
    }

    // MARK: Other displays

    private func label(_ name: String) -> some View {
        Label(name, systemImage: "display").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white.opacity(0.8)).frame(height: 16)
    }
    /// Smaller, and only to go there: order, full screen, close and minimise belong to the display with the pointer.
    private var others: some View {
        VStack(spacing: 26) {
            ForEach(model.others) { d in
                let width = min(112, StripLayout.tileWidth(count: d.tiles.count, screenWidth: model.screenWidth))
                VStack(spacing: 12) {
                    label(d.name)
                    HStack(spacing: StripLayout.gap) {
                        ForEach(Array(d.tiles.enumerated()), id: \.element.id) { i, tile in
                            let t = OverviewModel.Target.elsewhere(display: d.id, app: tile.id, onDesktop: false)
                            TileView(tile: tile, width: width, isCurrent: i == d.current, highlighted: model.hovered == t, tintOpacity: model.tintOpacity, pressed: model.pressed == t)
                                .overlay(there(t))
                                .accessibilityAction { model.goElsewhere(t) }
                        }
                    }
                    .padding(12)
                    .glass(24)
                    if !d.groups.isEmpty {
                        VStack(spacing: 8) {
                            ForEach(0..<((d.groups.count + 5) / 6), id: \.self) { row in
                                HStack(spacing: 10) { ForEach(d.groups.dropFirst(row * 6).prefix(6)) { chip($0, d.id) } }
                            }
                        }
                    }
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("overview")).minY } action: { model.othersTop = $0 }
        .onDisappear { model.othersTop = .infinity }
    }
    private func there(_ t: OverviewModel.Target) -> some View {
        MouseArea(onHover: { hover(t, $0) }, onPress: { model.pressed = $0 ? t : nil }, onClick: { model.goElsewhere(t) })
    }
    private func chip(_ g: GroupModel, _ display: String) -> some View {
        let t = OverviewModel.Target.elsewhere(display: display, app: g.id, onDesktop: true), on = model.hovered == t
        return HStack(spacing: 8) {
            Image(nsImage: g.icon).resizable().interpolation(.high).frame(width: 24, height: 24)
            Text(g.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
        }
        .foregroundStyle(.white)
        .padding(.vertical, 7).padding(.horizontal, 12)
        .background(Capsule().fill(.white.opacity(on ? 0.2 : 0.08)))
        .overlay { if on { Capsule().strokeBorder(Color.stripBlue, lineWidth: 2.5) } }
        .opacity(g.isDimmed && !on ? 0.5 : 1)
        .fixedSize()
        .overlay(there(t))
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton).accessibilityAction { model.goElsewhere(t) }
    }

    // MARK: Windows on the desktop

    private var windows: some View {
        VStack(spacing: 18) {
            ForEach(0..<((model.groups.count + 5) / 6), id: \.self) { row in      // centred rows of six
                HStack(spacing: 14) { ForEach(model.groups.dropFirst(row * 6).prefix(6)) { group($0) } }
            }
            if let id = model.expandedGroup, let g = model.groups.first(where: { $0.id == id }) { list(g) }
        }
        .frame(maxWidth: 1100)
        .padding(.horizontal, 40)
    }

    private func group(_ g: GroupModel) -> some View {
        let target = OverviewModel.Target.group(g.id), on = model.hovered == target
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return VStack(spacing: 8) {
            Image(nsImage: g.icon).resizable().interpolation(.high).frame(width: 52, height: 52)
            Text(g.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
            Text(model.isLowered(g.id) ? "Leaving full screen…" : g.isDimmed ? "Minimised or hidden" : g.count == 1 ? "1 window" : "\(g.count) windows")
                .font(.system(size: 11)).foregroundStyle(.white.opacity(0.65))
        }
        .foregroundStyle(.white)
        .padding(.vertical, 14).padding(.horizontal, 8)
        .frame(maxWidth: 170)
        .background(shape.fill(.white.opacity(on || model.expandedGroup == g.id ? 0.2 : 0.08)))
        .opacity(model.isLowered(g.id) ? 0.75 : isCarried(g.id) || model.working == target ? 0.3 : g.isDimmed && !on ? 0.5 : 1)
        .overlay { if on { shape.strokeBorder(Color.stripBlue, lineWidth: 3).shadow(color: .stripBlue.opacity(0.9), radius: 8) } }
        .scaleEffect(model.pressed == target ? 0.97 : on ? 1.05 : 1)
        .animation(reduceMotion ? nil : .snappy(duration: 0.14), value: on)
        .animation(reduceMotion ? nil : .snappy(duration: 0.1), value: model.pressed)
        .overlay(MouseArea(onHover: { hover(target, $0) }, onPress: { model.pressed = $0 ? target : nil }, onClick: { model.onGroup(g.id) },
                           onWheelClick: { _ in model.act(.close, target) },
                           onDrag: { model.drag(g.id, window: nil, $0, ended: $1) }, dragsAnyWay: true))
        .overlay(alignment: .topLeading) { controls(target, minimize: !g.isDimmed).padding(8) }
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton).accessibilityAction { model.onGroup(g.id) }
        .transition(.scale(scale: 0.85).combined(with: .opacity))
    }

    @ViewBuilder private func list(_ g: GroupModel) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            switch model.windowList {
            case .loading:
                ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(12)
            case .needsPermission:
                Text("Choosing a window by name needs \(Permission.control). Without it you can still go to the app.")
                    .font(.system(size: 13)).padding(8)
                HStack {
                    Button("Allow…") { model.onAskPermission() }.buttonStyle(.borderedProminent)
                    Button("Go to App") { model.onActivateGroup(g.id) }.buttonStyle(.bordered)
                }.padding(8)
            case .items(let items):
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(items) { w in
                            let target = OverviewModel.Target.window(w.id)
                                HStack {
                                    Text(w.title.isEmpty ? "Untitled window" : w.title).lineLimit(1)
                                    Spacer()
                                    if w.isMinimized, model.hovered != target { Text("Minimised").font(.system(size: 11)).foregroundStyle(.secondary) }
                                }
                                .padding(.horizontal, 12).padding(.vertical, 8).contentShape(Rectangle())
                                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.white.opacity(model.hovered == target ? 0.18 : 0)))
                                .opacity(isCarried(g.id, window: w.id) || model.working == target ? 0.3 : w.isMinimized ? 0.55 : 1)
                                .overlay(MouseArea(onHover: { hover(target, $0) }, onPress: { model.pressed = $0 ? target : nil }, onClick: { model.onWindow(w.id) },
                                                   onWheelClick: { _ in model.act(.close, target) },
                                                   onDrag: { model.drag(g.id, window: w.id, $0, ended: $1) }, dragsAnyWay: true))
                                .overlay(alignment: .trailing) { controls(target, minimize: !w.isMinimized).padding(.trailing, 8) }
                                .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton).accessibilityAction { model.onWindow(w.id) }
                        }
                        Button { model.onActivateGroup(g.id) } label: {
                            Text("Go to App").foregroundStyle(Color.stripBlue)
                                .padding(.horizontal, 12).padding(.vertical, 8).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
                .frame(maxHeight: 320).fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.system(size: 14)).foregroundStyle(.white)
        .padding(10).frame(width: 460).glass(20)
    }
}

/// Two apps on their way to one screen: each slides to its half, and the frame fills while macOS works. The other way round for a split.
struct MergingTile: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isSampleRendering) private var sample
    let tile: TileModel
    let width: CGFloat
    let comer: PairSide?
    @State private var arrived = false
    @State private var apart = false
    @State private var progress = 0.0
    /// About how long it takes. The frame gets slower towards the end, and never claims to be done.
    let seconds: Double

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: width * 0.15, style: .continuous), line = max(2, width * 0.022)
        ZStack {
            shape.fill(Color(white: 0.13))
            ZStack { ForEach(Array(tile.parts.prefix(2).enumerated()), id: \.element.id) { i, p in half(p).offset(x: place(i)) } }
                .frame(width: width, height: width).clipShape(shape)
            shape.strokeBorder(.white.opacity(0.18), lineWidth: line)
            shape.inset(by: line / 2).trim(from: 0, to: progress).stroke(Color.stripBlue, style: .init(lineWidth: line, lineCap: .round))
        }
        .frame(width: width, height: width)
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore).accessibilityLabel(tile.name)
        .onAppear {
            if sample { arrived = true; apart = comer == nil; progress = 0.55; return }
            withAnimation(reduceMotion ? nil : .spring(duration: 0.45, bounce: 0.18)) { arrived = true }
            withAnimation(.timingCurve(0.2, 0.35, 0.6, 1, duration: seconds)) { progress = 0.95 }
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.9).delay(0.5).repeatForever(autoreverses: true)) { apart = true }
        }
    }
    private func place(_ i: Int) -> CGFloat {
        let sign: CGFloat = i == 0 ? -1 : 1, rest = sign * (width * 0.235 + (apart ? width * (comer == nil ? 0.05 : 0.018) : 0))
        guard !arrived, let comer else { return rest }
        // The one that was here starts in the middle, the other comes in over the edge.
        return (comer == .left) == (i == 0) ? sign * width * 0.72 : 0
    }
    private func half(_ p: TileModel.Part) -> some View {
        let w = width * 0.43, h = width * 0.86, shape = RoundedRectangle(cornerRadius: width * 0.09, style: .continuous)
        return VStack(spacing: width * 0.06) {
            Image(nsImage: p.icon).resizable().interpolation(.high).scaledToFit().frame(width: width * 0.3, height: width * 0.3).shadow(color: .black.opacity(0.3), radius: 3, y: 1)
            if width > 100 { Text(p.name).font(.system(size: max(10, width * 0.075), weight: .medium)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.8).padding(.horizontal, 4) }
        }
        .frame(width: w, height: h)
        .background(shape.fill(Color(p.tint).opacity(p.picture == nil ? 0.45 : 0.15)))
        .background { if let i = p.picture { Image(nsImage: i).resizable().aspectRatio(contentMode: .fill).frame(width: w, height: h).clipped().overlay(.black.opacity(0.5)).clipShape(shape) } }
        .background(shape.fill(Color(white: 0.2)))
        .overlay(shape.strokeBorder(.white.opacity(0.22), lineWidth: 1))
    }
}

struct PaletteView: View {
    let selected: Palette?
    let choose: (Palette?) -> Void

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(30), spacing: 12), count: 4), spacing: 12) {
            ForEach(Palette.allCases, id: \.self) { c in
                Button { choose(c) } label: { dot(Circle().fill(Color(c.rgb)), on: selected == c) }
                    .buttonStyle(.plain).help(c.name).accessibilityLabel(c.name)
            }
            Button { choose(nil) } label: {
                dot(Circle().fill(AngularGradient(colors: [.red, .yellow, .green, .cyan, .blue, .purple, .red], center: .center)), on: selected == nil)
            }
            .buttonStyle(.plain).help("Automatic, from the icon").accessibilityLabel("Automatic")
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color(white: 0.16)))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.white.opacity(0.2)))
        .shadow(color: .black.opacity(0.4), radius: 14, y: 6)
    }
    private func dot(_ circle: some View, on: Bool) -> some View {
        circle.frame(width: 28, height: 28)
            .overlay { if on { Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundStyle(.white).shadow(radius: 1) } }
            .overlay(Circle().strokeBorder(.white.opacity(on ? 0.95 : 0.15), lineWidth: on ? 2 : 1))
    }
}
