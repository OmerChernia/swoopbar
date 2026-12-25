/// The mice whose thumb button is known.
public enum ThumbMouse: String, CaseIterable, Sendable {
    case mxMaster = "MX Master", m720 = "M720"

    /// Product ids over Bluetooth, for a mouse whose owner gave it another name.
    private var productIDs: Set<Int> {
        switch self {
        case .mxMaster: [0xB034]       // MX Master 3S
        case .m720: [0xB015]
        }
    }

    /// A connected Logitech device. macOS may not know the product id or the kind.
    public struct Candidate: Equatable, Sendable {
        public var name: String, productID: Int?, isMouse: Bool?
        public init(name: String, productID: Int? = nil, isMouse: Bool? = nil) { self.name = name; self.productID = productID; self.isMouse = isMouse }
        public var model: ThumbMouse? {
            // The id settles it: the M720 presents itself as a keyboard first, for its extra buttons.
            if let known = ThumbMouse.allCases.first(where: { m in productID.map { m.productIDs.contains($0) } ?? false }) { return known }
            return isMouse == false ? nil : ThumbMouse.allCases.first { name.contains($0.rawValue) }
        }
    }

    /// The mouse to use. With several, an MX Master goes before an M720.
    public static func choose(_ all: [Candidate]) -> (index: Int, model: ThumbMouse)? {
        for m in allCases { if let i = all.firstIndex(where: { $0.model == m }) { return (i, m) } }
        return nil
    }
}
