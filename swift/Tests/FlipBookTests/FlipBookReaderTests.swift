#if canImport(UIKit)
import SwiftUI
import UIKit
import XCTest

@testable import FlipBook

private final class FlipBookRenderRecorder {
    private(set) var entries: [String] = []

    func text(version: Int, pageID: Int, pane: FlipBookPane) -> Text {
        entries.append("\(version)-\(pageID)-\(pane.rawValue)")
        return Text("render \(version)")
    }

    func removeAll() {
        entries.removeAll()
    }
}

final class FlipBookReaderTests: XCTestCase {
    @MainActor
    func testVisibleSpreadPositionUsesPrimaryLeaf() {
        let companion = FlipBookHostingController(
            pageID: AnyHashable(2),
            pane: .companion,
            rootView: AnyView(EmptyView())
        )
        let primary = FlipBookHostingController(
            pageID: AnyHashable(3),
            pane: .primary,
            rootView: AnyView(EmptyView())
        )

        XCTAssertEqual(
            FlipBookVisiblePosition.logicalIndex(
                in: [companion, primary],
                usesSpreadLeaves: true,
                indexByID: [AnyHashable(2): 1, AnyHashable(3): 2]
            ),
            2
        )
        XCTAssertEqual(
            FlipBookVisiblePosition.logicalIndex(
                in: [companion],
                usesSpreadLeaves: false,
                indexByID: [AnyHashable(2): 1, AnyHashable(3): 2]
            ),
            1
        )
    }

    @MainActor
    func testDataUpdateRefreshesBothRealizedSpreadPanes() {
        let recorder = FlipBookRenderRecorder()
        let selection = Binding.constant(1)
        let pages = [FlipBookPageDescriptor(id: 1)]
        let configuration = FlipBookConfiguration.hebrew(usesSpread: true)
        let makeReader = { (version: Int) -> FlipBookReader<Int, Text> in
            FlipBookReader(
                pages: pages,
                selection: selection,
                configuration: configuration,
                content: { pageID, pane in
                    recorder.text(version: version, pageID: pageID, pane: pane)
                }
            )
        }
        let coordinator = FlipBookReaderCoordinator<Int, Text>()
        let container = FlipBookContainerViewController()

        coordinator.configure(container: container, parent: makeReader(0))
        recorder.removeAll()
        coordinator.configure(container: container, parent: makeReader(1))

        XCTAssertTrue(recorder.entries.contains("1-1-companion"))
        XCTAssertTrue(recorder.entries.contains("1-1-primary"))
    }

    @MainActor
    func testInterruptedGestureCannotFinishAnotherTurnOrChangeSelection() async throws {
        let container = FlipBookContainerViewController()
        let coordinator = FlipBookReaderCoordinator<Int, Text>()
        let commands = FlipBookTurnController()
        let cancellation = expectation(description: "Both gestures cancel exactly once")
        cancellation.expectedFulfillmentCount = 2
        cancellation.assertForOverFulfill = true
        var cancelled: [FlipBookTurnEvent] = []
        var selected = 20
        let reader = { (reduced: Bool) -> FlipBookReader<Int, Text> in
            FlipBookReader(
                pages: [10, 20, 30].map { FlipBookPageDescriptor(id: $0) },
                selection: Binding(get: { selected }, set: { selected = $0 }),
                configuration: .hebrew(usesSpread: reduced, reduceMotion: reduced),
                turnController: commands,
                appearance: FlipBookAppearance(accessibilityIdentifier: reduced ? "Scroll" : "Curl"),
                callbacks: FlipBookCallbacks(
                    onTurnCompleted: { _ in XCTFail("An interrupted turn must not complete") },
                    onTurnCancelled: { event in
                        cancelled.append(event)
                        cancellation.fulfill()
                    }
                ),
                content: { id, _ in Text(String(id)) }
            )
        }
        coordinator.configure(container: container, parent: reader(false))
        let old = try XCTUnwrap(container.children.first as? UIPageViewController)
        let source = try XCTUnwrap(old.viewControllers?.first)
        let next = try XCTUnwrap(coordinator.pageViewController(old, viewControllerAfter: source))
        coordinator.pageViewController(old, willTransitionTo: [next])
        commands.turnBackward(animated: false)
        XCTAssertEqual(selected, 20)

        coordinator.configure(container: container, parent: reader(true))
        let current = try assertScrollingReplacement(in: container, replacing: old)
        let visible = try XCTUnwrap(current.viewControllers?.first)
        let previous = try XCTUnwrap(coordinator.pageViewController(current, viewControllerAfter: visible))
        coordinator.pageViewController(current, willTransitionTo: [previous])
        coordinator.pageViewController(
            old, didFinishAnimating: true, previousViewControllers: [source], transitionCompleted: true)
        coordinator.pageViewController(
            current, didFinishAnimating: true, previousViewControllers: [visible], transitionCompleted: false)
        await fulfillment(of: [cancellation], timeout: 2)
        XCTAssertTrue(cancelled.allSatisfy(\.interactive))
        XCTAssertEqual(cancelled.map(\.targetIndex).sorted(), [0, 2])
        XCTAssertEqual(selected, 20)
    }

    @MainActor
    private func assertScrollingReplacement(
        in container: FlipBookContainerViewController, replacing old: UIPageViewController
    ) throws -> UIPageViewController {
        let current = try XCTUnwrap(container.children.first as? UIPageViewController)
        XCTAssertFalse(current === old)
        XCTAssertNil(old.delegate)
        XCTAssertNil(old.dataSource)
        XCTAssertEqual(current.transitionStyle, .scroll)
        XCTAssertFalse(current.isDoubleSided)
        XCTAssertEqual(container.view.accessibilityIdentifier, "Scroll")
        XCTAssertEqual(current.view.accessibilityIdentifier, "Scroll")
        return current
    }

    @MainActor
    func testReducedMotionSuppressesProgrammaticAnimationAndPublishesSelection() async throws {
        let container = FlipBookContainerViewController()
        let coordinator = FlipBookReaderCoordinator<Int, Text>()
        let commands = FlipBookTurnController()
        let completed = expectation(description: "Reduced-motion page turn")
        var selected = 10
        let reader = FlipBookReader(
            pages: [10, 20].map { FlipBookPageDescriptor(id: $0) },
            selection: Binding(get: { selected }, set: { selected = $0 }),
            configuration: .hebrew(usesSpread: true, reduceMotion: true),
            turnController: commands,
            callbacks: FlipBookCallbacks(
                onTurnCompleted: { event in
                    XCTAssertEqual(event.pageID, AnyHashable(20))
                    XCTAssertFalse(event.animated)
                    XCTAssertFalse(event.interactive)
                    completed.fulfill()
                }
            ),
            content: { id, _ in Text(String(id)) }
        )
        coordinator.configure(container: container, parent: reader)
        commands.turnForward()
        await fulfillment(of: [completed], timeout: 2)
        XCTAssertEqual(selected, 20)
        let controller = try XCTUnwrap(container.children.first as? UIPageViewController)
        XCTAssertEqual(controller.viewControllers?.count, 1)
        XCTAssertTrue(controller.view.isUserInteractionEnabled)
    }

    @MainActor
    func testRestoredPageIDSurvivesReorderAndRebinding() throws {
        let oldContainer = FlipBookContainerViewController()
        let oldCoordinator = FlipBookReaderCoordinator<Int, Text>()
        let container = FlipBookContainerViewController()
        let coordinator = FlipBookReaderCoordinator<Int, Text>()
        let commands = FlipBookTurnController()
        var selected = 10
        let reader = { (ids: [Int]) -> FlipBookReader<Int, Text> in
            FlipBookReader(
                pages: ids.map { FlipBookPageDescriptor(id: $0) },
                selection: Binding(get: { selected }, set: { selected = $0 }),
                configuration: .hebrew(usesSpread: false),
                turnController: commands
            ) { id, _ in Text(String(id)) }
        }
        oldCoordinator.configure(container: oldContainer, parent: reader([10, 20]))
        coordinator.configure(container: container, parent: reader([10, 20]))
        oldCoordinator.dismantle(container: oldContainer)
        commands.restore(FlipBookRestorationState(pageIndex: 1, usesSpread: true))
        XCTAssertEqual(selected, 20)
        coordinator.configure(container: container, parent: reader([20, 10]))
        let controller = try XCTUnwrap(container.children.first as? UIPageViewController)
        let hosted = try XCTUnwrap(controller.viewControllers?.first as? FlipBookHostingController)
        XCTAssertEqual(hosted.pageID, AnyHashable(20))
        XCTAssertEqual(selected, 20)
        coordinator.configure(container: container, parent: reader([]))
        XCTAssertTrue(container.children.isEmpty)
    }

    @MainActor
    func testArrowKeysMatchReadingDirection() {
        XCTAssertEqual(FlipBookLayoutDirection.rightToLeft.forwardKey.character, KeyEquivalent.leftArrow.character)
        XCTAssertEqual(FlipBookLayoutDirection.rightToLeft.backwardKey.character, KeyEquivalent.rightArrow.character)
        XCTAssertEqual(FlipBookLayoutDirection.leftToRight.forwardKey.character, KeyEquivalent.rightArrow.character)
        XCTAssertEqual(FlipBookLayoutDirection.leftToRight.backwardKey.character, KeyEquivalent.leftArrow.character)
    }
}
#endif
