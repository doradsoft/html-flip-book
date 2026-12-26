#if canImport(UIKit)
import SwiftUI
import UIKit

@MainActor
public final class FlipBookReaderCoordinator<ID: Hashable, Content: View>:
    NSObject, UIPageViewControllerDataSource, UIPageViewControllerDelegate
{
    private var parent: FlipBookReader<ID, Content>?
    private var pages: [FlipBookPageDescriptor<ID>] = []
    private var indexByID: [AnyHashable: Int] = [:]
    private var configuration = FlipBookConfiguration()
    private var pageController: UIPageViewController?
    private let realizedControllers = NSHashTable<FlipBookHostingController>.weakObjects()
    private var currentIndex = 0
    private var turnTracker = FlipBookTurnTracker()
    private var selectionAtTurnStart: ID?
    private var appliedInitialRestoration = false
    private var lastPublishedRestoration: FlipBookRestorationState?

    func configure(container: FlipBookContainerViewController, parent: FlipBookReader<ID, Content>) {
        let pagesChanged = pages != parent.pages
        let selectionChangedDuringTurn = turnTracker.hasPendingTurn && selectionAtTurnStart != parent.selection
        if pagesChanged || configuration != parent.configuration || selectionChangedDuringTurn {
            detachPageController(from: container)
        }
        if pagesChanged {
            pages = parent.pages
            indexByID = Dictionary(
                uniqueKeysWithValues: pages.enumerated().map { (AnyHashable($0.element.id), $0.offset) })
        }
        if self.parent?.turnController !== parent.turnController {
            self.parent?.turnController?.unbind(owner: self)
            parent.turnController?.bind(owner: self) { [weak self] action in
                self?.perform(action)
            }
        }
        self.parent = parent
        configuration = parent.configuration
        container.view.accessibilityIdentifier = parent.accessibilityIdentifier
        pageController?.view.accessibilityIdentifier = parent.accessibilityIdentifier
        guard !pages.isEmpty else { return }

        let selectedIndex = indexByID[AnyHashable(parent.selection)] ?? min(currentIndex, pages.count - 1)
        if pageController == nil {
            let restored = appliedInitialRestoration ? nil : parent.restorationState?.validated(pageCount: pages.count)
            appliedInitialRestoration = true
            installPageController(in: container)
            displayImmediately(index: restored?.pageIndex ?? selectedIndex)
            publishInitialPosition(restored: restored, originalSelection: parent.selection)
        } else if selectedIndex != currentIndex && !turnTracker.hasPendingTurn {
            turn(to: selectedIndex, animated: true)
        } else {
            refreshVisibleControllers()
        }
    }

    func dismantle(container: FlipBookContainerViewController) {
        detachPageController(from: container)
        parent?.turnController?.unbind(owner: self)
        parent = nil
    }

    public func pageViewController(
        _ pageViewController: UIPageViewController,
        viewControllerBefore viewController: UIViewController
    ) -> UIViewController? {
        guard pageViewController === pageController else { return nil }
        return neighboringController(for: viewController, edge: .before)
    }

    public func pageViewController(
        _ pageViewController: UIPageViewController,
        viewControllerAfter viewController: UIViewController
    ) -> UIViewController? {
        guard pageViewController === pageController else { return nil }
        return neighboringController(for: viewController, edge: .after)
    }

    public func pageViewController(
        _ pageViewController: UIPageViewController,
        willTransitionTo pendingViewControllers: [UIViewController]
    ) {
        guard pageViewController === pageController, !turnTracker.hasPendingTurn,
            let target = pendingViewControllers.compactMap({ index(of: $0) }).first(where: { $0 != currentIndex })
        else { return }
        beginTurn(to: target, animated: true, interactive: true)
    }

    public func pageViewController(
        _ pageViewController: UIPageViewController,
        didFinishAnimating finished: Bool,
        previousViewControllers: [UIViewController],
        transitionCompleted completed: Bool
    ) {
        guard pageViewController === pageController, turnTracker.pendingEvent?.interactive == true else { return }
        finishTurn(completed: completed)
    }
}

extension FlipBookReaderCoordinator {
    private func detachPageController(from container: FlipBookContainerViewController) {
        // Clear ownership first. A retired UIKit controller can deliver a late
        // callback while its replacement is already displaying another page.
        pageController = nil
        if case .cancelled(let event)? = turnTracker.finish(completed: false),
            let notify = parent?.onTurnCancelled
        {
            DispatchQueue.main.async { notify(event) }
        }
        selectionAtTurnStart = nil
        container.install(nil)
        realizedControllers.removeAllObjects()
    }

    private func installPageController(in container: FlipBookContainerViewController) {
        let curl = configuration.transitionStyle == .pageCurl
        let controller = UIPageViewController(
            transitionStyle: curl ? .pageCurl : .scroll,
            navigationOrientation: .horizontal,
            options: curl ? [.spineLocation: NSNumber(value: uiKitSpineLocation.rawValue)] : nil
        )
        controller.dataSource = self
        controller.delegate = self
        controller.isDoubleSided = configuration.doubleSided
        controller.view.backgroundColor = .clear
        controller.view.semanticContentAttribute =
            configuration.layoutDirection == .rightToLeft ? .forceRightToLeft : .forceLeftToRight
        controller.view.accessibilityIdentifier = container.view.accessibilityIdentifier
        pageController = controller
        container.install(controller)
    }

    private var uiKitSpineLocation: UIPageViewController.SpineLocation {
        switch configuration.spineLocation {
        case .minimum: return .min
        case .midpoint: return .mid
        case .maximum: return .max
        }
    }

    private func displayImmediately(index: Int) {
        currentIndex = index
        pageController?.setViewControllers(
            viewControllersForPage(index: index), direction: .forward, animated: false, completion: nil)
    }

    private func publishInitialPosition(restored: FlipBookRestorationState?, originalSelection: ID) {
        // SwiftUI bindings and application callbacks must be updated outside
        // make/updateUIViewController. Don't overwrite a newer consumer request.
        let index = currentIndex
        DispatchQueue.main.async { [weak self, weak pageController] in
            guard let self, let pageController, self.pageController === pageController,
                currentIndex == index, parent?.selection == originalSelection, !turnTracker.hasPendingTurn
            else { return }
            publishPosition()
            if let restored { parent?.onStateRestored?(restored) }
        }
    }

    private func publishPosition() {
        guard pages.indices.contains(currentIndex) else { return }
        let id = pages[currentIndex].id
        if parent?.selection != id { parent?.selection = id }
        let state = FlipBookRestorationState(pageIndex: currentIndex, usesSpread: configuration.usesSpread)
        guard state != lastPublishedRestoration else { return }
        lastPublishedRestoration = state
        parent?.onRestorationStateChange?(state)
    }
}

extension FlipBookReaderCoordinator {
    private func perform(_ action: FlipBookTurnController.Action) {
        guard !turnTracker.hasPendingTurn else { return }
        switch action {
        case .forward(let animated):
            turn(to: currentIndex + 1, animated: animated)
        case .backward(let animated):
            turn(to: currentIndex - 1, animated: animated)
        case .page(let id, let animated):
            guard let index = indexByID[id] else { return }
            turn(to: index, animated: animated)
        case .restore(let state):
            guard let restored = state.validated(pageCount: pages.count) else { return }
            displayImmediately(index: restored.pageIndex)
            publishPosition()
            parent?.onStateRestored?(restored)
        }
    }

    @discardableResult
    private func beginTurn(to index: Int, animated: Bool, interactive: Bool) -> UInt? {
        let event = FlipBookTurnEvent(
            sourceIndex: currentIndex, targetIndex: index, pageID: AnyHashable(pages[index].id),
            animated: animated, interactive: interactive
        )
        guard let token = turnTracker.begin(event) else { return nil }
        selectionAtTurnStart = parent?.selection
        return token
    }

    private func turn(to index: Int, animated: Bool) {
        let animate = animated && !configuration.reduceMotion
        guard let pageController, pages.indices.contains(index), currentIndex != index,
            let token = beginTurn(to: index, animated: animate, interactive: false)
        else { return }
        let forward = FlipBookNavigationPolicy.programmaticDirectionIsForward(
            from: currentIndex, to: index, transitionStyle: configuration.transitionStyle,
            layoutDirection: configuration.layoutDirection
        )
        pageController.view.isUserInteractionEnabled = false
        pageController.setViewControllers(
            viewControllersForPage(index: index), direction: forward ? .forward : .reverse, animated: animate
        ) { [weak self, weak pageController] finished in
            guard let self, let pageController, self.pageController === pageController else { return }
            finishTurn(completed: finished, token: token)
        }
    }

    private func finishTurn(completed: Bool, token: UInt? = nil) {
        guard let resolution = turnTracker.finish(completed: completed, token: token) else { return }
        selectionAtTurnStart = nil
        pageController?.view.isUserInteractionEnabled = true
        switch resolution {
        case .completed(let pending):
            let displayed =
                FlipBookVisiblePosition.logicalIndex(
                    in: pageController?.viewControllers ?? [], usesSpreadLeaves: configuration.doubleSided,
                    indexByID: indexByID
                ) ?? pending.targetIndex
            currentIndex = displayed
            let event = FlipBookTurnEvent(
                sourceIndex: pending.sourceIndex, targetIndex: displayed, pageID: AnyHashable(pages[displayed].id),
                animated: pending.animated, interactive: pending.interactive
            )
            publishPosition()
            parent?.onTurnCompleted?(event)
        case .cancelled(let event):
            if !event.interactive { displayImmediately(index: event.sourceIndex) }
            publishPosition()
            parent?.onTurnCancelled?(event)
        }
    }
}

extension FlipBookReaderCoordinator {
    private func index(of viewController: UIViewController) -> Int? {
        guard let hosted = viewController as? FlipBookHostingController else { return nil }
        return indexByID[hosted.pageID]
    }

    private func neighboringController(
        for viewController: UIViewController, edge: FlipBookDataSourceEdge
    ) -> UIViewController? {
        guard let hosted = viewController as? FlipBookHostingController, let index = index(of: hosted) else {
            return nil
        }
        if configuration.doubleSided {
            guard let pane = hosted.pane,
                let neighbor = FlipBookNavigationPolicy.spreadNeighbor(
                    pageIndex: index,
                    pane: pane,
                    edge: edge,
                    pageCount: pages.count,
                    layoutDirection: configuration.layoutDirection
                )
            else { return nil }
            return hostingController(page: pages[neighbor.pageIndex], pane: neighbor.pane)
        }
        let delta = FlipBookNavigationPolicy.uiKitDataSourceLogicalDelta(
            edge: edge, transitionStyle: configuration.transitionStyle, layoutDirection: configuration.layoutDirection
        )
        let targetIndex = index + delta
        guard pages.indices.contains(targetIndex) else { return nil }
        return hostingController(page: pages[targetIndex], pane: hosted.pane)
    }

    private func viewControllersForPage(index: Int) -> [UIViewController] {
        let page = pages[index]
        guard configuration.doubleSided else {
            return [hostingController(page: page, pane: configuration.usesSpread ? nil : .primary)]
        }
        return FlipBookNavigationPolicy.spreadPaneOrder(layoutDirection: configuration.layoutDirection)
            .map { pane in hostingController(page: page, pane: pane) }
    }

    private func hostingController(page: FlipBookPageDescriptor<ID>, pane: FlipBookPane?) -> UIViewController {
        let controller = FlipBookHostingController(
            pageID: AnyHashable(page.id), pane: pane, rootView: renderedView(page: page, pane: pane)
        )
        realizedControllers.add(controller)
        return controller
    }

    private func renderedView(page: FlipBookPageDescriptor<ID>, pane: FlipBookPane?) -> AnyView {
        guard let parent else { return AnyView(EmptyView()) }
        if let pane {
            let showsSpine = configuration.doubleSided
            let visible = pane == .primary || page.hasCompanion
            return AnyView(
                Group {
                    if visible { parent.content(page.id, pane) } else { Color.clear }
                }
                .overlay(alignment: pane == .primary ? .trailing : .leading) {
                    if showsSpine {
                        parent.spineEdgeColor.frame(width: 1).allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                .environment(\.layoutDirection, configuration.layoutDirection.textDirection)
            )
        }
        return AnyView(
            FlipBookSpreadComposite(
                layoutDirection: configuration.layoutDirection,
                companion: page.hasCompanion ? parent.content(page.id, .companion) : nil,
                primary: parent.content(page.id, .primary)
            )
        )
    }

    private func refreshVisibleControllers() {
        // UIKit can omit the companion leaf from a centered spread's viewControllers.
        for hosted in realizedControllers.allObjects {
            guard let index = index(of: hosted) else { continue }
            hosted.rootView = renderedView(page: pages[index], pane: hosted.pane)
        }
    }
}
#endif
