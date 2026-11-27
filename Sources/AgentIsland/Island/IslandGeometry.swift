import AppKit
import SwiftUI

enum AgentIslandTopBarHeightMode {
    case matchNotch
    case matchMenuBar
    case custom
}

enum AgentIslandScreenMetricsConfig {
    static let topBarHeightMode: AgentIslandTopBarHeightMode = .matchNotch
    static let customTopBarHeight: CGFloat = 37
    static let simulatedNotchWidthRatio: CGFloat = 0.14
    static let simulatedNotchMinWidth: CGFloat = 160
    static let simulatedNotchMaxWidth: CGFloat = 240
    static let compactSimulatedActiveExtraWidth: CGFloat = 88
    static let compactHardwareIdleExtraWidth: CGFloat = 64
    static let compactHardwareActiveExtraWidth: CGFloat = 64
    static let compactHardwareHiddenPullDistance: CGFloat = 48
}

enum AgentIslandGeometryConstants {
    static let expandedIslandMaxVisibleRows = 5
    static let expandedIslandMultiRowHeight: CGFloat = 64
    static let expandedIslandMultiRowGap: CGFloat = 6
    static let expandedIslandMultiRowSlotHeight = expandedIslandMultiRowHeight + expandedIslandMultiRowGap
    static let expandedIslandMultiVerticalPadding: CGFloat = 96
    static let expandedIslandCardHorizontalPadding: CGFloat = 18
    static let expandedIslandTopBarHeight: CGFloat = 24
    static let expandedIslandTopPadding: CGFloat = 7
    static let expandedIslandBodySpacing: CGFloat = 6
    static let expandedIslandBottomPadding: CGFloat = 16
    static let compactIslandBaseWidth: CGFloat = 210
    static let compactIdleQuotaChrome: CGFloat = 11 * 2 + 16 + 6
    static let compactIslandMinContentWidth: CGFloat = 80
    static let compactCollapseTrailingReservedWidth: CGFloat = 144
    static let compactIslandBadgeCollapseContentThreshold: CGFloat = 152
    static let compactIslandDetailCollapseContentThreshold: CGFloat = 190
    static let compactIslandCjkTitleMinimumWidth: CGFloat = 32
    static let compactIslandLatinTitleMinimumWidth: CGFloat = 40
    static let compactIslandTitleMaxWidthFraction: CGFloat = 0.44
    static let compactIslandDetailMinimumWidth: CGFloat = 64
    static let compactIslandStatusIconWidth: CGFloat = 18
    static let compactIslandCarrierInset: CGFloat = 20
    static let expandedIslandCarrierExpandedInset: CGFloat = 80
    static let expandedIslandMinContentWidth: CGFloat = 380
    static let expandedIslandDefaultContentWidth: CGFloat = 460
    static let expandedIslandMaxContentWidth: CGFloat = 920
    static let expandedIslandHardwareNotchSideWidth: CGFloat = 116
    static let expandedIslandHardwareNotchHorizontalPadding: CGFloat = 36
    static let expandedIslandScreenEdgeGutter: CGFloat = 112
    static let compactIslandResizeHitWidth: CGFloat = 18
    static let expandedIslandTopResizeInnerHitWidth: CGFloat = 16
    static let expandedIslandPanelResizeInnerHitWidth: CGFloat = 12
    static let expandedIslandResizeOuterHitWidth: CGFloat = 8
    static let expandedIslandMeasuredMinHeight: CGFloat = 118
    static let expandedIslandMaxHeight: CGFloat = 560
    static let expandedIslandCenterSnapDistance: CGFloat = 30
    static let expandedIslandLayoutEmitInterval: TimeInterval = 0.033
    static let hardwareNotchTextRevealStartSideWidth: CGFloat = 44
    static let hardwareNotchTextRevealDistance: CGFloat = 38
    static let hardwareNotchBadgeReservedInset: CGFloat = 9
    static let hardwareNotchMinimumSideInset: CGFloat = 7
    static let compactWidthSnapTolerance: CGFloat = 1.5
    static let agentIslandTopDragHitSlop: CGFloat = 2
    static let agentIslandClickDragTolerance: CGFloat = 4
    static let hardwareNotchCenterTolerance: CGFloat = 2
    static let agentIslandCarrierShrinkDelay: TimeInterval = 0.42
    static let expandedIslandHorizontalPadding: CGFloat = 38
    // System Dynamic Island (PROLED MacBook Pro) safe offset
    static let systemIslandExpandedHalfWidth: CGFloat = 131
    static let systemIslandGutter: CGFloat = 12
}

public enum AgentIslandScreenMetricsProvider {
    public static func allMetrics() -> [AgentIslandScreenMetrics] {
        NSScreen.screens.map { metrics(for: $0) }
    }

    public static func metrics(for screen: NSScreen?) -> AgentIslandScreenMetrics {
        guard let screen else {
            return .fallback
        }
        let frame = screen.frame.integral
        let menuBarHeight = max(0, screen.frame.maxY - screen.visibleFrame.maxY)
        let safeAreaTop = screen.safeAreaInsets.top
        let hasSystemIsland = screenHasSystemIsland(screen)
        return AgentIslandScreenMetrics(
            displayId: displayId(for: screen),
            frame: AgentIslandRect(
                x: Double(frame.minX),
                y: Double(frame.minY),
                width: Double(frame.width),
                height: Double(frame.height)
            ),
            hasNotch: !hasSystemIsland && screenHasNotch(screen),
            hasSystemIsland: hasSystemIsland,
            notchWidth: Double(hasSystemIsland ? simulatedNotchWidth(for: screen) : notchWidth(for: screen)),
            topBarHeight: Double(topBarHeight(menuBarHeight: menuBarHeight, safeAreaTop: safeAreaTop)),
            menuBarHeight: Double(menuBarHeight),
            safeAreaTop: Double(safeAreaTop),
            isMain: NSScreen.main == screen,
            signature: signature(for: screen)
        )
    }

    public static func preferredDisplayId() -> Int? {
        guard let screen = preferredScreen() else { return nil }
        return displayId(for: screen)
    }

    public static func screenHasNotch(_ screen: NSScreen) -> Bool {
        screen.auxiliaryTopLeftArea != nil || screen.auxiliaryTopRightArea != nil
    }

    public static func screenHasSystemIsland(_ screen: NSScreen) -> Bool {
        let hudSelector = NSSelectorFromString("_centerHUDDefaultFrame")
        if screen.responds(to: hudSelector),
           let value = screen.value(forKey: "_centerHUDDefaultFrame") as? NSValue,
           !value.rectValue.isEmpty {
            return true
        }
        let displayNumber = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
        guard displayNumber != 0, CGDisplayIsBuiltin(displayNumber) != 0 else {
            return false
        }
        let touchSelector = NSSelectorFromString("touchCapabilities")
        guard screen.responds(to: touchSelector),
              let capabilities = screen.value(forKey: "touchCapabilities") as? NSNumber else {
            return false
        }
        return capabilities.uintValue & 1 != 0
    }

    public static func notchWidth(for screen: NSScreen) -> CGFloat {
        let leftWidth = screen.auxiliaryTopLeftArea?.width ?? 0
        let rightWidth = screen.auxiliaryTopRightArea?.width ?? 0
        if leftWidth > 0 || rightWidth > 0 {
            return max(1, screen.frame.width - leftWidth - rightWidth)
        }
        return simulatedNotchWidth(for: screen)
    }

    public static func displayId(for screen: NSScreen) -> Int {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.intValue ?? 0
    }

    public static func signature(for screen: NSScreen) -> String {
        let frame = screen.frame.integral
        return "\(Int(frame.minX)):\(Int(frame.minY)):\(Int(frame.width)):\(Int(frame.height)):\(displayId(for: screen))"
    }

    private static func topBarHeight(menuBarHeight: CGFloat, safeAreaTop: CGFloat) -> CGFloat {
        func resolvedMenuBarHeight() -> CGFloat {
            if menuBarHeight > 5 { return menuBarHeight }
            if let main = NSScreen.main {
                let mainMenuBarHeight = main.frame.maxY - main.visibleFrame.maxY
                if mainMenuBarHeight > 5 { return mainMenuBarHeight }
            }
            return 25
        }

        switch AgentIslandScreenMetricsConfig.topBarHeightMode {
        case .matchNotch:
            return safeAreaTop > 0 ? safeAreaTop : resolvedMenuBarHeight()
        case .matchMenuBar:
            return resolvedMenuBarHeight()
        case .custom:
            return max(15, min(AgentIslandScreenMetricsConfig.customTopBarHeight, 60))
        }
    }

    private static func simulatedNotchWidth(for screen: NSScreen) -> CGFloat {
        min(
            AgentIslandScreenMetricsConfig.simulatedNotchMaxWidth,
            max(
                AgentIslandScreenMetricsConfig.simulatedNotchMinWidth,
                screen.frame.width * AgentIslandScreenMetricsConfig.simulatedNotchWidthRatio
            )
        )
    }

    private static func preferredScreen() -> NSScreen? {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return NSScreen.main }
        if let notchedScreen = screens.first(where: { screenHasNotch($0) || screenHasSystemIsland($0) }) {
            return notchedScreen
        }
        return NSScreen.main ?? screens.first
    }
}

public struct AgentIslandLayout: Equatable {
    public let width: CGFloat
    public let height: CGFloat
    public let carrierInset: CGFloat
    public let menuBarZoneHeight: CGFloat
    public let topExtension: CGFloat
    public let bottomRadius: CGFloat
    public let shadowRadius: CGFloat
    public let shadowY: CGFloat
    public let shadowOpacity: Double
    public let expanded: Bool
    public let hasHardwareNotch: Bool
    public let notchWidth: CGFloat

    public var hardwareNotchHidden: Bool {
        hasHardwareNotch && !expanded && width <= notchWidth + 1
    }

    public static func compute(
        state: AgentIslandDisplayState,
        availableFrameWidth: CGFloat,
        locallyHovered: Bool,
        notchBaselineHeight: CGFloat,
        screenMetrics: AgentIslandScreenMetrics = .fallback,
        hardwareNotchLayoutEnabled: Bool = true,
        preferredContentWidth: CGFloat? = nil
    ) -> AgentIslandLayout {
        let expanded = state.mode == "expanded"
        let hasSession = state.totalCount > 0
        let notchStatus = state.notchStatus
        let layoutScreenMetrics = hardwareNotchLayoutEnabled
            ? screenMetrics
            : screenMetrics.disablingHardwareNotchLayout()
        let compactBadgeWidth = !expanded && layoutScreenMetrics.hasNotch && hasSession
            ? PillBadge.intrinsicWidth(pillSnapshot: state.pillSnapshot, compact: true)
            : 0
        let baseWidth = computeWidth(
            expanded: expanded,
            hasSession: hasSession,
            availableFrameWidth: availableFrameWidth,
            screenMetrics: layoutScreenMetrics,
            preferredContentWidth: preferredContentWidth,
            compactBadgeWidth: compactBadgeWidth
        )
        var width = baseWidth
        if !expanded, state.compactReminder != nil {
            let minimumReminderWidth = layoutScreenMetrics.hasNotch
                ? defaultCompactWidth(hasSession: true, screenMetrics: layoutScreenMetrics, compactBadgeWidth: compactBadgeWidth)
                : AgentIslandGeometryConstants.compactIslandStatusIconWidth + 14 + 22
                    + PillBadge.intrinsicWidth(pillSnapshot: state.pillSnapshot, compact: true)
            width = min(max(baseWidth, minimumReminderWidth), max(1, availableFrameWidth - AgentIslandGeometryConstants.compactIslandCarrierInset * 2))
        }
        let height = computeHeight(state: state, expanded: expanded, notchBaselineHeight: notchBaselineHeight)
        let shape = shapeForStatus(notchStatus)
        let shadow = shadowForStatus(notchStatus)
        let shadowVisible = state.shadowVisible || locallyHovered
        return AgentIslandLayout(
            width: width,
            height: height,
            carrierInset: expanded ? AgentIslandGeometryConstants.expandedIslandCarrierExpandedInset : AgentIslandGeometryConstants.compactIslandCarrierInset,
            menuBarZoneHeight: max(8, notchBaselineHeight),
            topExtension: shape.topExtension,
            bottomRadius: shape.bottomRadius,
            shadowRadius: shadow.radius,
            shadowY: shadow.y,
            shadowOpacity: shadowVisible ? shadow.opacity : 0,
            expanded: expanded,
            hasHardwareNotch: layoutScreenMetrics.hasNotch,
            notchWidth: CGFloat(layoutScreenMetrics.notchWidth)
        )
    }

    private static func computeWidth(
        expanded: Bool,
        hasSession: Bool,
        availableFrameWidth: CGFloat,
        screenMetrics: AgentIslandScreenMetrics,
        preferredContentWidth: CGFloat?,
        compactBadgeWidth: CGFloat
    ) -> CGFloat {
        let idleExpandedWidth = max(380, minContentWidth(expanded: true, screenMetrics: screenMetrics))
        let carrierInset = expanded ? AgentIslandGeometryConstants.expandedIslandCarrierExpandedInset : AgentIslandGeometryConstants.compactIslandCarrierInset
        let availableWidth = max(1, availableFrameWidth - carrierInset * 2)
        if expanded {
            let minExpanded = minContentWidth(expanded: true, screenMetrics: screenMetrics)
            let preferred = preferredContentWidth.map {
                min(AgentIslandGeometryConstants.expandedIslandMaxContentWidth, max(minExpanded, $0))
            }
            return min(preferred ?? (hasSession ? max(AgentIslandGeometryConstants.expandedIslandDefaultContentWidth, minExpanded) : idleExpandedWidth), availableWidth)
        }
        let preferred = preferredContentWidth.map { desiredWidth in
            let maxWidth = min(AgentIslandGeometryConstants.expandedIslandMaxContentWidth, availableWidth)
            let minWidth = min(minContentWidth(expanded: false, screenMetrics: screenMetrics), maxWidth)
            let clampedWidth = min(maxWidth, max(minWidth, desiredWidth))
            return snappedCompactHardwareWidth(
                desiredWidth: desiredWidth,
                clampedWidth: clampedWidth,
                maxWidth: maxWidth,
                hasSession: hasSession,
                screenMetrics: screenMetrics,
                compactBadgeWidth: compactBadgeWidth
            )
        }
        let defaultWidth = defaultCompactWidth(
            hasSession: hasSession,
            screenMetrics: screenMetrics,
            compactBadgeWidth: compactBadgeWidth
        )
        return min(preferred ?? defaultWidth, availableWidth)
    }

    public static func minContentWidth(expanded: Bool, screenMetrics: AgentIslandScreenMetrics) -> CGFloat {
        if expanded {
            if screenMetrics.hasNotch {
                return max(
                    AgentIslandGeometryConstants.expandedIslandMinContentWidth,
                    CGFloat(screenMetrics.notchWidth)
                        + AgentIslandGeometryConstants.expandedIslandHardwareNotchSideWidth * 2
                        + AgentIslandGeometryConstants.expandedIslandHardwareNotchHorizontalPadding
                )
            }
            return AgentIslandGeometryConstants.expandedIslandMinContentWidth
        }
        if screenMetrics.hasNotch {
            return max(1, CGFloat(screenMetrics.notchWidth))
        }
        return AgentIslandGeometryConstants.compactIslandMinContentWidth
    }

    public static func hardwareNotchBadgeSideWidth(compactBadgeWidth: CGFloat) -> CGFloat {
        compactBadgeWidth + AgentIslandGeometryConstants.hardwareNotchBadgeReservedInset
    }

    public static func defaultCompactWidth(
        hasSession: Bool,
        screenMetrics: AgentIslandScreenMetrics,
        compactBadgeWidth: CGFloat = 0
    ) -> CGFloat {
        let notchWidth = CGFloat(screenMetrics.notchWidth)
        if screenMetrics.hasNotch {
            let baseExtra = hasSession
                ? AgentIslandScreenMetricsConfig.compactHardwareActiveExtraWidth
                : AgentIslandScreenMetricsConfig.compactHardwareIdleExtraWidth
            let badgeExtra = hasSession
                ? hardwareNotchBadgeSideWidth(compactBadgeWidth: compactBadgeWidth) * 2
                : 0
            let extra = max(baseExtra, badgeExtra)
            return max(AgentIslandGeometryConstants.compactIslandBaseWidth, notchWidth + extra)
        }
        let extra = hasSession ? AgentIslandScreenMetricsConfig.compactSimulatedActiveExtraWidth : 0
        return max(AgentIslandGeometryConstants.compactIslandBaseWidth, notchWidth + extra)
    }

    public static func snappedCompactHardwareWidth(
        desiredWidth: CGFloat,
        clampedWidth: CGFloat,
        maxWidth: CGFloat,
        hasSession: Bool,
        screenMetrics: AgentIslandScreenMetrics,
        compactBadgeWidth: CGFloat = 0
    ) -> CGFloat {
        guard screenMetrics.hasNotch else {
            return clampedWidth
        }
        let hiddenWidth = min(maxWidth, max(1, CGFloat(screenMetrics.notchWidth)))
        let baseBasicWidth = min(
            maxWidth,
            max(hiddenWidth, defaultCompactWidth(hasSession: hasSession, screenMetrics: screenMetrics))
        )
        let basicWidth = min(
            maxWidth,
            max(
                hiddenWidth,
                defaultCompactWidth(
                    hasSession: hasSession,
                    screenMetrics: screenMetrics,
                    compactBadgeWidth: compactBadgeWidth
                )
            )
        )
        let gap = baseBasicWidth - hiddenWidth
        guard gap > 8 else { return hiddenWidth }
        let hiddenThreshold = baseBasicWidth - min(
            AgentIslandScreenMetricsConfig.compactHardwareHiddenPullDistance,
            max(24, gap * 0.5)
        )
        if desiredWidth <= hiddenThreshold {
            return hiddenWidth
        }
        if desiredWidth <= baseBasicWidth {
            return basicWidth
        }
        return clampedWidth
    }

    private static func computeHeight(
        state: AgentIslandDisplayState,
        expanded: Bool,
        notchBaselineHeight: CGFloat
    ) -> CGFloat {
        if !expanded {
            return max(8, notchBaselineHeight)
        }
        if state.measuredContentHeight > 0 {
            return min(
                AgentIslandGeometryConstants.expandedIslandMaxHeight,
                max(AgentIslandGeometryConstants.expandedIslandMeasuredMinHeight, CGFloat(ceil(state.measuredContentHeight + 8)))
            )
        }
        if state.totalCount == 0 {
            return 164
        }
        if state.displaySurface == "sessionList" {
            let visibleRows = min(max(1, state.totalCount), AgentIslandGeometryConstants.expandedIslandMaxVisibleRows)
            return min(
                AgentIslandGeometryConstants.expandedIslandMaxHeight,
                max(
                    188,
                    AgentIslandGeometryConstants.expandedIslandMultiVerticalPadding
                        + CGFloat(visibleRows) * AgentIslandGeometryConstants.expandedIslandMultiRowSlotHeight
                )
            )
        }
        return 320
    }

    private static func shapeForStatus(_ status: String) -> (topExtension: CGFloat, bottomRadius: CGFloat) {
        switch status {
        case "expanded":
            return (14, 24)
        default:
            return (3, 12)
        }
    }

    private static func shadowForStatus(_ status: String) -> (radius: CGFloat, y: CGFloat, opacity: Double) {
        switch status {
        case "peek":
            return (7, 2, 0.46)
        default:
            return (6, 0, 0.7)
        }
    }
}

/// Panel silhouette adapted from Code Island's MIT-licensed NotchPanelShape (Copyright (c) 2026 wxtsky).
struct NotchShape: Shape {
    var topExtension: CGFloat
    var bottomRadius: CGFloat
    var minHeight: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topExtension, bottomRadius) }
        set {
            topExtension = newValue.first
            bottomRadius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let ext = topExtension
        let maxY = max(rect.maxY, rect.minY + minHeight)
        let br = min(bottomRadius, rect.width / 4, (maxY - rect.minY) / 2)
        let k: CGFloat = 0.62

        var path = Path()
        path.move(to: CGPoint(x: rect.minX - ext, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX + ext, y: rect.minY))
        path.addCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY + ext),
            control1: CGPoint(x: rect.maxX + ext * 0.35, y: rect.minY),
            control2: CGPoint(x: rect.maxX, y: rect.minY + ext * 0.35)
        )
        path.addLine(to: CGPoint(x: rect.maxX, y: maxY - br))
        path.addCurve(
            to: CGPoint(x: rect.maxX - br, y: maxY),
            control1: CGPoint(x: rect.maxX, y: maxY - br * (1 - k)),
            control2: CGPoint(x: rect.maxX - br * (1 - k), y: maxY)
        )
        path.addLine(to: CGPoint(x: rect.minX + br, y: maxY))
        path.addCurve(
            to: CGPoint(x: rect.minX, y: maxY - br),
            control1: CGPoint(x: rect.minX + br * (1 - k), y: maxY),
            control2: CGPoint(x: rect.minX, y: maxY - br * (1 - k))
        )
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + ext))
        path.addCurve(
            to: CGPoint(x: rect.minX - ext, y: rect.minY),
            control1: CGPoint(x: rect.minX, y: rect.minY + ext * 0.35),
            control2: CGPoint(x: rect.minX - ext * 0.35, y: rect.minY)
        )
        path.closeSubpath()
        return path
    }
}

public enum AgentIslandFramePlanner {
    public static func targetScreens(
        from screens: [AgentIslandScreenMetrics],
        target: IslandDisplayTarget
    ) -> [AgentIslandScreenMetrics] {
        let activeScreens = screens.isEmpty ? [.fallback] : screens
        switch target {
        case .allDisplays:
            return activeScreens
        case .primaryOnly:
            if let main = activeScreens.first(where: \.isMain) {
                return [main]
            }
            return [activeScreens[0]]
        case .notchedOnly:
            if let notched = activeScreens.first(where: { $0.hasNotch || $0.hasSystemIsland }) {
                return [notched]
            }
            if let main = activeScreens.first(where: \.isMain) {
                return [main]
            }
            return [activeScreens[0]]
        }
    }

    public static func computeCarrierFrames(
        state: AgentIslandDisplayState,
        screens: [AgentIslandScreenMetrics],
        settings: AppSettings,
        statesByDisplayId: [Int: AgentIslandDisplayState]? = nil
    ) -> [AgentIslandCarrierFrame] {
        let activeScreens = targetScreens(from: screens, target: settings.displayTarget)
        return activeScreens.map { screen in
            let stateForDisplay = statesByDisplayId?[screen.displayId] ?? state
            return computeCarrierFrame(
                state: stateForDisplay,
                screen: screen,
                preference: settings.layoutPreference(for: screen.displayId)
            )
        }
    }

    /// Uses ONE constant carrier window size (`max(compact, expanded)` width and fixed expanded height)
    /// across both compact and expanded states, matching Cindy `service.ts` `computeNativeFrame`,
    /// so macOS never animates or jitters an NSPanel resize on expand/collapse.
    public static func computeCarrierFrame(
        state: AgentIslandDisplayState,
        screen: AgentIslandScreenMetrics,
        preference: DisplayLayoutPreference
    ) -> AgentIslandCarrierFrame {
        let expanded = state.mode == "expanded"
        let hasSession = state.totalCount > 0
        let expandedInset = AgentIslandGeometryConstants.expandedIslandCarrierExpandedInset
        let availableContentWidth = min(
            max(0, CGFloat(screen.frame.width) - AgentIslandGeometryConstants.expandedIslandScreenEdgeGutter),
            AgentIslandGeometryConstants.expandedIslandMaxContentWidth
        )

        let defaultExpandedWidth = AgentIslandGeometryConstants.expandedIslandDefaultContentWidth
        let compactBadgeWidth = (screen.hasNotch && hasSession)
            ? PillBadge.intrinsicWidth(pillSnapshot: state.pillSnapshot, compact: true)
            : 0
        let defaultCompactWidth = AgentIslandLayout.defaultCompactWidth(
            hasSession: hasSession,
            screenMetrics: screen,
            compactBadgeWidth: compactBadgeWidth
        )

        let minExpanded = min(
            AgentIslandLayout.minContentWidth(expanded: true, screenMetrics: screen),
            availableContentWidth
        )
        let minCompact = min(
            AgentIslandLayout.minContentWidth(expanded: false, screenMetrics: screen),
            availableContentWidth
        )

        let desiredCompactWidth = preference.compactContentWidth.map { CGFloat($0) } ?? defaultCompactWidth
        let desiredExpandedWidth = preference.expandedContentWidth.map { CGFloat($0) } ?? defaultExpandedWidth

        let compactWidth = clamp(desiredCompactWidth, min: minCompact, max: availableContentWidth)
        let expandedWidth = clamp(desiredExpandedWidth, min: minExpanded, max: availableContentWidth)

        let activeContentWidth = expanded ? expandedWidth : compactWidth
        let carrierContentWidth = max(compactWidth, expandedWidth)
        let carrierWidth = round(carrierContentWidth + expandedInset * 2)
        let carrierHeight = round(AgentIslandGeometryConstants.expandedIslandMaxHeight + expandedInset)

        let centerXRatio: CGFloat
        if let saved = preference.centerXRatio {
            centerXRatio = CGFloat(clamp(saved, min: 0, max: 1))
        } else if screen.hasSystemIsland {
            let defaultCenterOffset = AgentIslandGeometryConstants.systemIslandExpandedHalfWidth
                + AgentIslandGeometryConstants.systemIslandGutter
                + defaultCompactWidth / 2
            let desiredCenter = CGFloat(screen.frame.width) / 2 + defaultCenterOffset
            centerXRatio = CGFloat(clamp(Double(desiredCenter / CGFloat(screen.frame.width)), min: 0, max: 1))
        } else {
            centerXRatio = 0.5
        }

        let desiredCenterX = CGFloat(screen.frame.x) + CGFloat(screen.frame.width) * centerXRatio
        let minCenter = CGFloat(screen.frame.x) + carrierWidth / 2
        let maxCenter = CGFloat(screen.frame.x + screen.frame.width) - carrierWidth / 2
        let clampedCenterX: CGFloat
        if minCenter > maxCenter {
            clampedCenterX = CGFloat(screen.frame.x + screen.frame.width / 2)
        } else {
            clampedCenterX = clamp(desiredCenterX, min: minCenter, max: maxCenter)
        }

        return AgentIslandCarrierFrame(
            x: Double(round(clampedCenterX - carrierWidth / 2)),
            y: screen.frame.y,
            width: Double(carrierWidth),
            height: Double(carrierHeight),
            displayId: screen.displayId,
            displayBounds: screen.frame,
            contentWidth: Double(activeContentWidth)
        )
    }

    private static func clamp<T: Comparable>(_ value: T, min minVal: T, max maxVal: T) -> T {
        if maxVal < minVal { return minVal }
        return Swift.min(maxVal, Swift.max(minVal, value))
    }
}
