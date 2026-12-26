#if canImport(UIKit)
import UIKit

@MainActor
enum FlipBookVisiblePosition {

    static func logicalIndex(
        in viewControllers: [UIViewController],
        usesSpreadLeaves: Bool,
        indexByID: [AnyHashable: Int]
    ) -> Int? {
        for case let hosted as FlipBookHostingController in viewControllers {
            guard !usesSpreadLeaves || hosted.pane == .primary else { continue }
            if let index = indexByID[hosted.pageID] { return index }
        }
        return nil
    }

}
#endif
