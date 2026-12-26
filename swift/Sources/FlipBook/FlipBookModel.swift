import Foundation

public enum FlipBookPane: String, Codable, Equatable, Sendable {
    case primary
    case companion
}

public enum FlipBookLayoutDirection: String, Codable, Equatable, Sendable {
    case leftToRight
    case rightToLeft
}

public enum FlipBookTransitionStyle: String, Codable, Equatable, Sendable {
    case pageCurl
    case scroll
}

public enum FlipBookSpineLocation: String, Codable, Equatable, Sendable {
    case minimum
    case midpoint
    case maximum
}

public struct FlipBookConfiguration: Equatable, Sendable {
    private var preferredTransition: FlipBookTransitionStyle
    public var layoutDirection: FlipBookLayoutDirection
    public var usesSpread: Bool
    public var reduceMotion: Bool

    public var transitionStyle: FlipBookTransitionStyle {
        get { reduceMotion ? .scroll : preferredTransition }
        set { preferredTransition = newValue }
    }

    // A centered curl requires exactly two physical leaves. A scrolling
    // spread instead renders both panes inside one hosted controller.
    public var doubleSided: Bool { usesSpread && transitionStyle == .pageCurl }

    public var spineLocation: FlipBookSpineLocation {
        if doubleSided { return .midpoint }
        return layoutDirection == .rightToLeft ? .maximum : .minimum
    }

    public init(
        transitionStyle: FlipBookTransitionStyle = .pageCurl,
        layoutDirection: FlipBookLayoutDirection = .rightToLeft,
        usesSpread: Bool = false,
        reduceMotion: Bool = false
    ) {
        preferredTransition = transitionStyle
        self.layoutDirection = layoutDirection
        self.usesSpread = usesSpread
        self.reduceMotion = reduceMotion
    }

    public static func hebrew(usesSpread: Bool, reduceMotion: Bool = false) -> FlipBookConfiguration {
        FlipBookConfiguration(usesSpread: usesSpread, reduceMotion: reduceMotion)
    }
}

public struct FlipBookPageDescriptor<ID: Hashable>: Equatable {
    public let id: ID
    public let hasCompanion: Bool

    public init(id: ID, hasCompanion: Bool = true) {
        self.id = id
        self.hasCompanion = hasCompanion
    }
}

public struct FlipBookRestorationState: Codable, Equatable, Sendable {
    public static let currentSchema = 1

    public let schema: Int
    public let pageIndex: Int
    public let usesSpread: Bool

    public init(pageIndex: Int, usesSpread: Bool) {
        schema = Self.currentSchema
        self.pageIndex = pageIndex
        self.usesSpread = usesSpread
    }

    public init(schema: Int, pageIndex: Int, usesSpread: Bool) {
        self.schema = schema
        self.pageIndex = pageIndex
        self.usesSpread = usesSpread
    }

    public func validated(pageCount: Int) -> FlipBookRestorationState? {
        guard schema == Self.currentSchema,
            pageCount > 0,
            (0..<pageCount).contains(pageIndex)
        else {
            return nil
        }
        return self
    }
}

public struct FlipBookTurnEvent: Equatable {
    public let sourceIndex: Int
    public let targetIndex: Int
    public let pageID: AnyHashable
    public let animated: Bool
    public let interactive: Bool

    public init(sourceIndex: Int, targetIndex: Int, pageID: AnyHashable, animated: Bool, interactive: Bool) {
        self.sourceIndex = sourceIndex
        self.targetIndex = targetIndex
        self.pageID = pageID
        self.animated = animated
        self.interactive = interactive
    }
}

public enum FlipBookTurnResolution: Equatable {
    case completed(FlipBookTurnEvent)
    case cancelled(FlipBookTurnEvent)
}

/// Only one turn may be active. A delayed completion must carry the token
/// of the turn it began, even when the same page is requested again.
public struct FlipBookTurnTracker: Equatable {
    private(set) var pendingEvent: FlipBookTurnEvent?
    private var generation: UInt = 0

    public var hasPendingTurn: Bool {
        pendingEvent != nil
    }

    public init() {}

    @discardableResult
    public mutating func begin(_ event: FlipBookTurnEvent) -> UInt? {
        guard !hasPendingTurn else { return nil }
        generation &+= 1
        pendingEvent = event
        return generation
    }

    public mutating func finish(completed: Bool, token: UInt? = nil) -> FlipBookTurnResolution? {
        guard let event = pendingEvent, token == nil || token == generation else {
            return nil
        }
        pendingEvent = nil
        return completed ? .completed(event) : .cancelled(event)
    }

    public mutating func cancelPending() {
        pendingEvent = nil
    }
}

public struct FlipBookLeafLocation: Equatable, Sendable {
    public let pageIndex: Int
    public let pane: FlipBookPane

    public init(pageIndex: Int, pane: FlipBookPane) {
        self.pageIndex = pageIndex
        self.pane = pane
    }
}

public enum FlipBookNavigationPolicy {
    public static func programmaticDirectionIsForward(
        from sourceIndex: Int,
        to targetIndex: Int,
        transitionStyle: FlipBookTransitionStyle = .pageCurl,
        layoutDirection: FlipBookLayoutDirection = .leftToRight
    ) -> Bool {
        let forwardDelta = uiKitDataSourceLogicalDelta(
            edge: .after, transitionStyle: transitionStyle, layoutDirection: layoutDirection
        )
        return (targetIndex >= sourceIndex) == (forwardDelta > 0)
    }

    public static func dataSourceLogicalDelta(
        edge: FlipBookDataSourceEdge
    ) -> Int {
        switch edge {
        case .before:
            return -1
        case .after:
            return 1
        }
    }

    /// Page-curl uses logical book order. UIKit's scroll transition exposes
    /// physical leaf order instead, so RTL flips the edge vocabulary there.
    public static func uiKitDataSourceLogicalDelta(
        edge: FlipBookDataSourceEdge,
        transitionStyle: FlipBookTransitionStyle,
        layoutDirection: FlipBookLayoutDirection
    ) -> Int {
        let delta = dataSourceLogicalDelta(edge: edge)
        guard transitionStyle == .scroll, layoutDirection == .rightToLeft else {
            return delta
        }
        return -delta
    }

    public static func spreadPaneOrder(layoutDirection: FlipBookLayoutDirection) -> [FlipBookPane] {
        layoutDirection == .rightToLeft ? [.companion, .primary] : [.primary, .companion]
    }

    public static func spreadNeighbor(
        pageIndex: Int,
        pane: FlipBookPane,
        edge: FlipBookDataSourceEdge,
        pageCount: Int,
        layoutDirection: FlipBookLayoutDirection
    ) -> FlipBookLeafLocation? {
        let order = spreadPaneOrder(layoutDirection: layoutDirection)
        guard pageCount > 0,
            let panePosition = order.firstIndex(of: pane)
        else {
            return nil
        }
        let delta = edge == .after ? 1 : -1
        let leafPosition = pageIndex * order.count + panePosition + delta
        guard leafPosition >= 0, leafPosition < pageCount * order.count else {
            return nil
        }
        return FlipBookLeafLocation(
            pageIndex: leafPosition / order.count,
            pane: order[leafPosition % order.count]
        )
    }
}

public enum FlipBookDataSourceEdge: Equatable, Sendable {
    case before
    case after
}

/// Commands issued while another turn is in progress are ignored.
@MainActor
public final class FlipBookTurnController {
    enum Action {
        case forward(animated: Bool)
        case backward(animated: Bool)
        case page(id: AnyHashable, animated: Bool)
        case restore(FlipBookRestorationState)
    }

    private var actionHandler: ((Action) -> Void)?
    private weak var owner: AnyObject?

    public nonisolated init() {}

    public func turnForward(animated: Bool = true) {
        actionHandler?(.forward(animated: animated))
    }

    public func turnBackward(animated: Bool = true) {
        actionHandler?(.backward(animated: animated))
    }

    public func turnToPage(id: AnyHashable, animated: Bool = true) {
        actionHandler?(.page(id: id, animated: animated))
    }

    public func restore(_ state: FlipBookRestorationState) {
        actionHandler?(.restore(state))
    }

    func bind(owner: AnyObject, actionHandler: @escaping (Action) -> Void) {
        self.owner = owner
        self.actionHandler = actionHandler
    }

    func unbind(owner: AnyObject) {
        guard self.owner === owner else { return }
        self.owner = nil
        actionHandler = nil
    }
}
