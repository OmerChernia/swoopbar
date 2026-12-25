import SwiftUI
import SwoopbarCore

public final class StripModel: ObservableObject {
    @Published public var tiles: [TileModel] = []
    /// The app in use when the hold began.
    @Published public var current = 0
    @Published public var selected = 0
    @Published public var tileWidth: CGFloat = 156
    @Published public var tintOpacity = 0.375
    @Published public var visible = false
    public init() {}
}

/// Shown while the thumb is held.
public struct StripView: View {
    @ObservedObject var model: StripModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    public init(model: StripModel) { self.model = model }

    public var body: some View {
        HStack(spacing: StripLayout.gap) {
            ForEach(Array(model.tiles.enumerated()), id: \.element.id) { i, tile in
                TileView(tile: tile, width: model.tileWidth, isCurrent: i == model.current, highlighted: i == model.selected, tintOpacity: model.tintOpacity)
            }
        }
        .padding(StripLayout.padding)
        .glass(30)
        .environment(\.layoutDirection, .leftToRight)
        .scaleEffect(model.visible || reduceMotion ? 1 : 0.97)
        .opacity(model.visible ? 1 : 0)
        .animation(.easeOut(duration: reduceMotion ? 0.08 : model.visible ? 0.14 : 0.09), value: model.visible)
        .padding(24)     // room for the glow
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}
