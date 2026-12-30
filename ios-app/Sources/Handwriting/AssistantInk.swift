import PencilKit

/// Marks ink written by the assistant, so handwriting training never learns its own output as the user's.
/// The signature sits in the high half of `randomSeed`, which travels with a stroke through move, erase,
/// restyle and saving; the low half keeps the old seed's lower 15 bits.
enum AssistantInk {
    private static let signature: UInt32 = 0x4E4D

    static func mark(_ strokes: [PKStroke]) -> [PKStroke] {
        strokes.map { stroke in
            // InkBuilder adds a piece index to the seed; bit 15 stays clear so that cannot carry into the signature.
            let seed = (signature << 16) | (stroke.randomSeed & 0x7FFF)
            return PKStroke(ink: stroke.ink, path: stroke.path, transform: stroke.transform, mask: stroke.mask, randomSeed: seed)
        }
    }

    static func isMarked(_ stroke: PKStroke) -> Bool { stroke.randomSeed >> 16 == signature }
}
