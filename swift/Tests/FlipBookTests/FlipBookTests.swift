import XCTest

@testable import FlipBook

final class FlipBookTests: XCTestCase {

    func testHebrewConfigurationUsesRightSpineForSinglePageAndCenteredSpread() {
        let single = FlipBookConfiguration.hebrew(usesSpread: false)
        let spread = FlipBookConfiguration.hebrew(usesSpread: true)

        XCTAssertEqual(single.transitionStyle, .pageCurl)
        XCTAssertEqual(single.layoutDirection, .rightToLeft)
        XCTAssertEqual(single.spineLocation, .maximum)
        XCTAssertFalse(single.doubleSided)
        XCTAssertTrue(spread.doubleSided)
        XCTAssertEqual(spread.spineLocation, .midpoint)
        XCTAssertTrue(spread.usesSpread)
    }

    func testScrollDataSourceDirectionFlipsOnlyForRightToLeftScroll() {
        XCTAssertEqual(
            FlipBookNavigationPolicy.uiKitDataSourceLogicalDelta(
                edge: .before,
                transitionStyle: .scroll,
                layoutDirection: .rightToLeft
            ),
            1
        )
        XCTAssertEqual(
            FlipBookNavigationPolicy.uiKitDataSourceLogicalDelta(
                edge: .after,
                transitionStyle: .scroll,
                layoutDirection: .rightToLeft
            ),
            -1
        )
        XCTAssertEqual(
            FlipBookNavigationPolicy.uiKitDataSourceLogicalDelta(
                edge: .before,
                transitionStyle: .pageCurl,
                layoutDirection: .rightToLeft
            ),
            -1
        )
        XCTAssertEqual(
            FlipBookNavigationPolicy.uiKitDataSourceLogicalDelta(
                edge: .before,
                transitionStyle: .scroll,
                layoutDirection: .leftToRight
            ),
            -1
        )
    }

    func testProgrammaticTurnDirectionFollowsLogicalPageOrder() {
        XCTAssertTrue(
            FlipBookNavigationPolicy.programmaticDirectionIsForward(
                from: 0,
                to: 1
            )
        )
        XCTAssertFalse(
            FlipBookNavigationPolicy.programmaticDirectionIsForward(
                from: 1,
                to: 0
            )
        )
    }

    func testHebrewDataSourceEdgesKeepLogicalForwardOrder() {
        XCTAssertEqual(
            FlipBookNavigationPolicy.dataSourceLogicalDelta(edge: .before),
            -1
        )
        XCTAssertEqual(
            FlipBookNavigationPolicy.dataSourceLogicalDelta(edge: .after),
            1
        )
    }

    func testHebrewSpreadPlacesCompanionOnTheLeftAndPrimaryPerekOnTheRight() {
        XCTAssertEqual(
            FlipBookNavigationPolicy.spreadPaneOrder(layoutDirection: .rightToLeft),
            [.companion, .primary]
        )
        XCTAssertEqual(
            FlipBookNavigationPolicy.spreadPaneOrder(layoutDirection: .leftToRight),
            [.primary, .companion]
        )
    }

    func testHebrewSpreadNeighborsKeepCompanionAndPrimaryPairedByLogicalPage() {
        let acrossCompanion = FlipBookNavigationPolicy.spreadNeighbor(
            pageIndex: 4,
            pane: .companion,
            edge: .after,
            pageCount: 929,
            layoutDirection: .rightToLeft
        )
        let acrossPrimary = FlipBookNavigationPolicy.spreadNeighbor(
            pageIndex: 4,
            pane: .primary,
            edge: .after,
            pageCount: 929,
            layoutDirection: .rightToLeft
        )
        let backAcrossCompanion = FlipBookNavigationPolicy.spreadNeighbor(
            pageIndex: 4,
            pane: .companion,
            edge: .before,
            pageCount: 929,
            layoutDirection: .rightToLeft
        )

        XCTAssertEqual(acrossCompanion, FlipBookLeafLocation(pageIndex: 4, pane: .primary))
        XCTAssertEqual(acrossPrimary, FlipBookLeafLocation(pageIndex: 5, pane: .companion))
        XCTAssertEqual(backAcrossCompanion, FlipBookLeafLocation(pageIndex: 3, pane: .primary))
    }

    func testRestorationStateAcceptsOnlyCurrentSchemaAndExistingPages() {
        let valid = FlipBookRestorationState(pageIndex: 2, usesSpread: true)
        XCTAssertEqual(valid.validated(pageCount: 929), valid)
        XCTAssertNil(FlipBookRestorationState(pageIndex: -1, usesSpread: false).validated(pageCount: 929))
        XCTAssertNil(FlipBookRestorationState(pageIndex: 929, usesSpread: false).validated(pageCount: 929))
        XCTAssertNil(
            FlipBookRestorationState(schema: 99, pageIndex: 2, usesSpread: false).validated(pageCount: 929)
        )
    }

    func testCancelledTurnResolvesOnceWithoutMutatingToTheTarget() {
        var tracker = FlipBookTurnTracker()
        let event = FlipBookTurnEvent(
            sourceIndex: 3,
            targetIndex: 4,
            pageID: AnyHashable(5),
            animated: true,
            interactive: true
        )
        tracker.begin(event)

        XCTAssertEqual(tracker.finish(completed: false), .cancelled(event))
        XCTAssertNil(tracker.finish(completed: false))
        XCTAssertFalse(tracker.hasPendingTurn)
    }

    func testCompletedTurnResolvesOnce() {
        var tracker = FlipBookTurnTracker()
        let event = FlipBookTurnEvent(
            sourceIndex: 3,
            targetIndex: 4,
            pageID: AnyHashable(5),
            animated: true,
            interactive: false
        )
        tracker.begin(event)

        XCTAssertEqual(tracker.finish(completed: true), .completed(event))
        XCTAssertNil(tracker.finish(completed: true))
    }

    func testProgrammaticTurnCannotReplaceActiveGesture() {
        var tracker = FlipBookTurnTracker()
        let drag = FlipBookTurnEvent(
            sourceIndex: 1, targetIndex: 2, pageID: 3, animated: true, interactive: true
        )
        let button = FlipBookTurnEvent(
            sourceIndex: 1, targetIndex: 0, pageID: 1, animated: true, interactive: false
        )
        tracker.begin(drag)
        tracker.begin(button)
        XCTAssertEqual(tracker.finish(completed: false), .cancelled(drag))
        tracker.begin(button)
        XCTAssertEqual(tracker.finish(completed: true), .completed(button))
    }

    func testInterruptedTurnCannotCompleteNewerRequestForSamePage() throws {
        var tracker = FlipBookTurnTracker()
        let event = FlipBookTurnEvent(
            sourceIndex: 0, targetIndex: 1, pageID: 42, animated: true, interactive: false
        )
        let stale = try XCTUnwrap(tracker.begin(event))
        XCTAssertNil(tracker.begin(event))
        XCTAssertEqual(tracker.finish(completed: false), .cancelled(event))
        let current = try XCTUnwrap(tracker.begin(event))
        XCTAssertNil(tracker.finish(completed: true, token: stale))
        XCTAssertTrue(tracker.hasPendingTurn)
        XCTAssertEqual(tracker.finish(completed: true, token: current), .completed(event))
        XCTAssertNil(tracker.finish(completed: true, token: current))
    }

    func testMotionAndSpreadChangesDeriveValidSpineAndLeafCount() {
        var config = FlipBookConfiguration.hebrew(usesSpread: true, reduceMotion: true)
        XCTAssertEqual(config.transitionStyle, .scroll)
        XCTAssertFalse(config.doubleSided)
        config.reduceMotion = false
        XCTAssertEqual(config.transitionStyle, .pageCurl)
        XCTAssertEqual(config.spineLocation, .midpoint)
        XCTAssertTrue(config.doubleSided)
        config.usesSpread = false
        XCTAssertEqual(config.spineLocation, .maximum)
        XCTAssertFalse(config.doubleSided)
        config.layoutDirection = .leftToRight
        XCTAssertEqual(config.spineLocation, .minimum)
    }

    func testProgrammaticDirectionMatchesPhysicalScrollAndLogicalCurlOrder() {
        for style in [FlipBookTransitionStyle.scroll, .pageCurl] {
            for direction in [FlipBookLayoutDirection.rightToLeft, .leftToRight] {
                let after = FlipBookNavigationPolicy.uiKitDataSourceLogicalDelta(
                    edge: .after, transitionStyle: style, layoutDirection: direction
                )
                for delta in [-1, 1] {
                    XCTAssertEqual(
                        FlipBookNavigationPolicy.programmaticDirectionIsForward(
                            from: 1, to: 1 + delta, transitionStyle: style, layoutDirection: direction
                        ),
                        delta == after
                    )
                }
            }
        }
    }

    func testBothReadingDirectionsConstrainNeighborsToTheBook() {
        for direction in [FlipBookLayoutDirection.rightToLeft, .leftToRight] {
            let order = FlipBookNavigationPolicy.spreadPaneOrder(layoutDirection: direction)
            XCTAssertNil(
                FlipBookNavigationPolicy.spreadNeighbor(
                    pageIndex: 0, pane: order[0], edge: .before, pageCount: 2, layoutDirection: direction
                ))
            XCTAssertNil(
                FlipBookNavigationPolicy.spreadNeighbor(
                    pageIndex: 1, pane: order[1], edge: .after, pageCount: 2, layoutDirection: direction
                ))
        }
    }

}
