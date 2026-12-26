#if canImport(UIKit)
import SwiftUI
import UIKit

extension FlipBookLayoutDirection {
    public var forwardKey: KeyEquivalent { self == .rightToLeft ? .leftArrow : .rightArrow }
    public var backwardKey: KeyEquivalent { self == .rightToLeft ? .rightArrow : .leftArrow }
    var textDirection: LayoutDirection { self == .rightToLeft ? .rightToLeft : .leftToRight }
}

public final class FlipBookContainerViewController: UIViewController {
    private weak var hostedPageController: UIPageViewController?

    func install(_ pageController: UIPageViewController?) {
        guard hostedPageController !== pageController else {
            return
        }
        if let existing = hostedPageController {
            existing.dataSource = nil
            existing.delegate = nil
            existing.willMove(toParent: nil)
            existing.view.removeFromSuperview()
            existing.removeFromParent()
        }
        hostedPageController = pageController
        guard let pageController else { return }

        addChild(pageController)
        pageController.view.frame = view.bounds
        pageController.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(pageController.view)
        pageController.didMove(toParent: self)
    }

}

final class FlipBookHostingController: UIHostingController<AnyView> {
    let pageID: AnyHashable
    let pane: FlipBookPane?

    init(pageID: AnyHashable, pane: FlipBookPane?, rootView: AnyView) {
        self.pageID = pageID
        self.pane = pane
        super.init(rootView: rootView)
        view.backgroundColor = .clear
    }

    @available(*, unavailable)
    required dynamic init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) is unavailable")
    }
}

public struct FlipBookAppearance {
    let accessibilityIdentifier: String
    let spineEdgeColor: Color

    public init(accessibilityIdentifier: String = "FlipBookReader", spineEdgeColor: Color = .clear) {
        self.accessibilityIdentifier = accessibilityIdentifier
        self.spineEdgeColor = spineEdgeColor
    }
}

public struct FlipBookCallbacks {
    let onTurnCompleted: ((FlipBookTurnEvent) -> Void)?
    let onTurnCancelled: ((FlipBookTurnEvent) -> Void)?
    let onRestorationStateChange: ((FlipBookRestorationState) -> Void)?
    let onStateRestored: ((FlipBookRestorationState) -> Void)?

    public init(
        onTurnCompleted: ((FlipBookTurnEvent) -> Void)? = nil,
        onTurnCancelled: ((FlipBookTurnEvent) -> Void)? = nil,
        onRestorationStateChange: ((FlipBookRestorationState) -> Void)? = nil,
        onStateRestored: ((FlipBookRestorationState) -> Void)? = nil
    ) {
        self.onTurnCompleted = onTurnCompleted
        self.onTurnCancelled = onTurnCancelled
        self.onRestorationStateChange = onRestorationStateChange
        self.onStateRestored = onStateRestored
    }
}

/// A page list with stable, unique IDs. Supply paired primary and companion
/// content for a spread. The binding follows completed turns and restorations.
public struct FlipBookReader<ID: Hashable, Content: View>: UIViewControllerRepresentable {
    public typealias PageContent = (ID, FlipBookPane) -> Content

    @Binding var selection: ID

    let pages: [FlipBookPageDescriptor<ID>]
    let configuration: FlipBookConfiguration
    let turnController: FlipBookTurnController?
    let restorationState: FlipBookRestorationState?
    let appearance: FlipBookAppearance
    let callbacks: FlipBookCallbacks
    let content: PageContent

    public init(
        pages: [FlipBookPageDescriptor<ID>],
        selection: Binding<ID>,
        configuration: FlipBookConfiguration = FlipBookConfiguration(),
        turnController: FlipBookTurnController? = nil,
        restorationState: FlipBookRestorationState? = nil,
        appearance: FlipBookAppearance = FlipBookAppearance(),
        callbacks: FlipBookCallbacks = FlipBookCallbacks(),
        @ViewBuilder content: @escaping PageContent
    ) {
        self.pages = pages
        _selection = selection
        self.configuration = configuration
        self.turnController = turnController
        self.restorationState = restorationState
        self.appearance = appearance
        self.callbacks = callbacks
        self.content = content
    }

    public func makeCoordinator() -> FlipBookReaderCoordinator<ID, Content> {
        FlipBookReaderCoordinator()
    }

    public func makeUIViewController(context: Context) -> FlipBookContainerViewController {
        let container = FlipBookContainerViewController()
        context.coordinator.configure(container: container, parent: self)
        return container
    }

    public func updateUIViewController(_ container: FlipBookContainerViewController, context: Context) {
        context.coordinator.configure(container: container, parent: self)
    }

    public static func dismantleUIViewController(
        _ container: FlipBookContainerViewController, coordinator: FlipBookReaderCoordinator<ID, Content>
    ) {
        coordinator.dismantle(container: container)
    }
}
#endif
