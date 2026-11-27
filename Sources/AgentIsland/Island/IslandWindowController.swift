import AppKit
import QuartzCore
import SwiftUI

final class AgentIslandPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class AgentIslandContentRootView: NSView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private final class AgentIslandHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class AgentIslandController {
    private enum PanelDragMode {
        case move
        case resizeLeft
        case resizeRight

        var eventName: String {
            switch self {
            case .move: return "move"
            case .resizeLeft: return "resize-left"
            case .resizeRight: return "resize-right"
            }
        }
    }

    private enum PanelCursorKind: Equatable {
        case system
        case frameResizeLeft
        case frameResizeRight

        var cursor: NSCursor {
            switch self {
            case .frameResizeLeft: return agentIslandFrameResizeCursor(edge: .left)
            case .frameResizeRight: return agentIslandFrameResizeCursor(edge: .right)
            case .system: return NSCursor.arrow
            }
        }

        func set() { cursor.set() }
    }

    private enum PanelPointerHit: Equatable {
        case resizeLeft
        case resizeRight
        case menuBar
        case panel
        case outside

        var resizeMode: PanelDragMode? {
            switch self {
            case .resizeLeft: return .resizeLeft
            case .resizeRight: return .resizeRight
            default: return nil
            }
        }
    }

    private enum CompactWidthSnapMode: Equatable {
        case free
        case hidden
        case basic
    }

    private struct PanelDragInteraction {
        let mode: PanelDragMode
        let startMouseX: CGFloat
        let startMouseY: CGFloat
        let startFrame: NSRect
        let startLayout: AgentIslandLayout
        let startContentWidth: CGFloat
    }

    private let model = AgentIslandModel()
    private let panel: AgentIslandPanel
    private let contentRoot = AgentIslandContentRootView()
    private let eventSink: ([String: Any]) -> Void
    private let containsAnyPanel: (NSPoint) -> Bool
    private var lastCarrierFrame: AgentIslandCarrierFrame?
    private var lastCocoaFrame: NSRect?
    private var lastLayout = AgentIslandLayout.compute(
        state: .empty,
        availableFrameWidth: 680,
        locallyHovered: false,
        notchBaselineHeight: 24,
        screenMetrics: .fallback
    )
    private var lastCompactIslandWidth: CGFloat?
    private var globalClickMonitor: Any?
    private var localClickMonitor: Any?
    private var globalMoveMonitor: Any?
    private var localMoveMonitor: Any?
    private var globalMouseUpMonitor: Any?
    private var localMouseUpMonitor: Any?
    private var screenParameterObserver: NSObjectProtocol?
    private var workspaceWakeObserver: NSObjectProtocol?
    private var activeSpaceObserver: NSObjectProtocol?
    private var screenMetricsTimer: Timer?
    private var dragInteraction: PanelDragInteraction?
    private var didApplyDragLayout = false
    private var pendingMoveInteraction: PanelDragInteraction?
    private var lastMoveTime: TimeInterval = 0
    private var lastLayoutEmitTime: TimeInterval = 0
    private var lastMenuBarHover = false
    private var lastPanelHover = false
    private var interactionPollTimer: Timer?
    private var pendingCarrierFrameTimer: Timer?
    private var pendingCarrierFrame: NSRect?
    private var deferredInteractionUpdate: (
        state: AgentIslandDisplayState,
        frame: AgentIslandCarrierFrame,
        filter: AgentFilter,
        filterCounts: [AgentFilter: Int],
        inspected: MonitoredSession?
    )?
    private var activeCursorKind: PanelCursorKind = .system
    private var pushedCursorKind: PanelCursorKind?
    private var lastInteractiveSnapMode: CompactWidthSnapMode = .free
    private var snapAnimationGeneration = 0
    private var activeSnapAnimationTargetFrame: NSRect?

    init(
        eventSink: @escaping ([String: Any]) -> Void,
        containsAnyPanel: @escaping (NSPoint) -> Bool = { _ in false }
    ) {
        self.eventSink = eventSink
        self.containsAnyPanel = containsAnyPanel
        panel = AgentIslandPanel(
            contentRect: NSRect(x: 0, y: 0, width: 680, height: 54),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.popUpMenuWindow)) + 2)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.acceptsMouseMovedEvents = true
        contentRoot.frame = NSRect(x: 0, y: 0, width: 680, height: 54)
        let hostingView = AgentIslandHostingView(rootView: AgentIslandRootView(model: model, eventSink: eventSink))
        hostingView.frame = contentRoot.bounds
        hostingView.autoresizingMask = [.width, .height]
        contentRoot.addSubview(hostingView)
        panel.contentView = contentRoot
        installEventMonitors()
    }

    deinit {
        close()
    }

    func close() {
        cancelPendingCarrierFrame()
        stopInteractionPoller()
        stopGlobalMoveMonitor()
        deferredInteractionUpdate = nil
        model.mascotAnimationsActive = false
        emitHover(menuBar: false, panel: false)
        panel.orderOut(nil)
        removeEventMonitors()
    }

    func contains(screenPoint: NSPoint) -> Bool {
        hitTestInteraction(screenPoint: screenPoint) != .outside
    }

    private var lastAppliedVisualSignature: (
        state: AgentIslandDisplayState,
        frame: AgentIslandCarrierFrame,
        filter: AgentFilter,
        filterCounts: [AgentFilter: Int],
        inspected: MonitoredSession?
    )?

    func apply(
        state: AgentIslandDisplayState,
        frame: AgentIslandCarrierFrame,
        selectedFilter: AgentFilter,
        filterCounts: [AgentFilter: Int],
        inspectedSession: MonitoredSession?
    ) {
        if let prev = lastAppliedVisualSignature,
           isVisuallyEquivalent(prev.state, state),
           prev.frame == frame,
           prev.filter == selectedFilter,
           prev.filterCounts == filterCounts,
           prev.inspected == inspectedSession {
            return
        }

        lastCarrierFrame = frame
        let screen = screenForFrame(frame)
        let screenMetrics = AgentIslandScreenMetricsProvider.metrics(for: screen)
        let notchBaselineHeight = CGFloat(screenMetrics.topBarHeight)
        let preferredContentWidth = frame.contentWidth.map { CGFloat($0) }
        let hardwareNotchLayoutEnabled = isHardwareNotchLayoutEnabled(
            frame: convertToCocoaFrame(frame, screen: screen, carrierHeight: CGFloat(frame.height)),
            expanded: state.mode == "expanded",
            screenMetrics: screenMetrics,
            screen: screen
        )
        let layout = AgentIslandLayout.compute(
            state: state,
            availableFrameWidth: CGFloat(frame.width),
            locallyHovered: model.locallyHovered,
            notchBaselineHeight: notchBaselineHeight,
            screenMetrics: screenMetrics,
            hardwareNotchLayoutEnabled: hardwareNotchLayoutEnabled,
            preferredContentWidth: preferredContentWidth
        )
        let cocoaFrame = convertToCocoaFrame(
            frame,
            screen: screen,
            carrierHeight: max(CGFloat(frame.height), ceil(layout.height + layout.carrierInset))
        )
        if pendingMoveInteraction != nil || dragInteraction != nil {
            deferredInteractionUpdate = (state, frame, selectedFilter, filterCounts, inspectedSession)
            cancelPendingCarrierFrame()
            return
        }

        lastAppliedVisualSignature = (state, frame, selectedFilter, filterCounts, inspectedSession)
        rememberLayout(layout)
        if state.mode == "expanded" {
            cancelPendingCarrierFrame()
        }
        let carrierGrowsAroundPanel = lastCocoaFrame != nil
            && cocoaFrame.minX <= panel.frame.minX + 0.5
            && cocoaFrame.maxX >= panel.frame.maxX - 0.5
            && cocoaFrame.height >= panel.frame.height - 0.5
        let shouldResizeCarrierBeforeState = (state.mode == "expanded" || carrierGrowsAroundPanel)
            && lastCocoaFrame != cocoaFrame
        let shouldDelayCarrierShrink = state.visible
            && model.state.mode == "expanded"
            && state.mode != "expanded"
            && lastCocoaFrame != cocoaFrame
        if shouldResizeCarrierBeforeState {
            setPanelFrame(cocoaFrame, animated: lastCocoaFrame != nil)
            lastCocoaFrame = cocoaFrame
        }
        let nextMascotAnimationsActive = state.visible && !layout.hardwareNotchHidden
        let shouldRestartMascotAnimations = nextMascotAnimationsActive && !model.mascotAnimationsActive
        withAnimation(.spring(response: 0.42, dampingFraction: 0.82)) {
            model.carrierWidth = CGFloat(frame.width)
            model.preferredContentWidth = preferredContentWidth
            model.notchBaselineHeight = notchBaselineHeight
            model.screenMetrics = screenMetrics
            model.hardwareNotchLayoutEnabled = hardwareNotchLayoutEnabled
            model.mascotAnimationsActive = nextMascotAnimationsActive
            if shouldRestartMascotAnimations {
                model.mascotAnimationEpoch += 1
            }
            model.selectedFilter = selectedFilter
            model.filterCounts = filterCounts
            model.inspectedSession = inspectedSession
            model.state = state
        }
        if shouldDelayCarrierShrink {
            scheduleCarrierFrame(cocoaFrame, after: AgentIslandGeometryConstants.agentIslandCarrierShrinkDelay)
        } else if !shouldResizeCarrierBeforeState
            && lastCocoaFrame != cocoaFrame
            && pendingCarrierFrame != cocoaFrame {
            cancelPendingCarrierFrame()
            setPanelFrame(cocoaFrame, animated: lastCocoaFrame != nil)
            lastCocoaFrame = cocoaFrame
        }
        if state.visible {
            panel.orderFrontRegardless()
            handleMouseMoved(screenPoint: NSEvent.mouseLocation, force: true)
            refreshInteractionPoller()
        } else {
            stopInteractionPoller()
            stopGlobalMoveMonitor()
            emitHover(menuBar: false, panel: false)
            panel.orderOut(nil)
        }
    }

    private func isVisuallyEquivalent(_ a: AgentIslandDisplayState, _ b: AgentIslandDisplayState) -> Bool {
        a.visible == b.visible
            && a.mode == b.mode
            && a.notchStatus == b.notchStatus
            && a.displayPolicy == b.displayPolicy
            && a.displaySurface == b.displaySurface
            && a.layoutMode == b.layoutMode
            && a.shadowVisible == b.shadowVisible
            && a.currentSessionId == b.currentSessionId
            && a.expandedDisplayId == b.expandedDisplayId
            && a.pillSnapshot == b.pillSnapshot
            && a.sessions == b.sessions
            && a.totalCount == b.totalCount
            && abs(a.measuredContentHeight - b.measuredContentHeight) < 0.5
            && a.soundEnabled == b.soundEnabled
            && a.mascotSkin == b.mascotSkin
            && a.compactReminder == b.compactReminder
            && a.contextWarningTokens == b.contextWarningTokens
            && a.contextDangerTokens == b.contextDangerTokens
    }

    private func installEventMonitors() {
        let clickMask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: clickMask) { [weak self] event in
            DispatchQueue.main.async {
                self?.handleGlobalMouseDown(event: event)
            }
        }
        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: clickMask) { [weak self] event in
            self?.handleMouseDown(event: event)
            if self?.dragInteraction != nil { return nil }
            return event
        }

        refreshGlobalMoveMonitor()
        let moveMask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
        localMoveMonitor = NSEvent.addLocalMonitorForEvents(matching: moveMask) { [weak self] event in
            self?.handleMouseEvent(event)
            if self?.dragInteraction != nil { return nil }
            return event
        }

        let mouseUpMask: NSEvent.EventTypeMask = [.leftMouseUp]
        globalMouseUpMonitor = NSEvent.addGlobalMonitorForEvents(matching: mouseUpMask) { [weak self] event in
            DispatchQueue.main.async {
                self?.handleMouseUp(event: event)
            }
        }
        localMouseUpMonitor = NSEvent.addLocalMonitorForEvents(matching: mouseUpMask) { [weak self] event in
            self?.handleMouseUp(event: event)
            return event
        }

        screenParameterObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.scheduleScreenMetricsPublish()
        }
        workspaceWakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.scheduleScreenMetricsPublish()
        }
        activeSpaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.scheduleScreenMetricsPublish()
        }
    }

    private func removeEventMonitors() {
        for monitor in [
            globalClickMonitor,
            localClickMonitor,
            globalMoveMonitor,
            localMoveMonitor,
            globalMouseUpMonitor,
            localMouseUpMonitor,
        ] {
            if let monitor { NSEvent.removeMonitor(monitor) }
        }
        globalClickMonitor = nil
        localClickMonitor = nil
        globalMoveMonitor = nil
        localMoveMonitor = nil
        globalMouseUpMonitor = nil
        localMouseUpMonitor = nil
        if let screenParameterObserver { NotificationCenter.default.removeObserver(screenParameterObserver) }
        if let workspaceWakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(workspaceWakeObserver) }
        if let activeSpaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(activeSpaceObserver) }
        screenParameterObserver = nil
        workspaceWakeObserver = nil
        activeSpaceObserver = nil
        screenMetricsTimer?.invalidate()
        screenMetricsTimer = nil
    }

    private func refreshGlobalMoveMonitor() {
        if shouldRunGlobalMoveMonitor() {
            startGlobalMoveMonitor()
        } else {
            stopGlobalMoveMonitor()
        }
    }

    private func startGlobalMoveMonitor() {
        if globalMoveMonitor != nil { return }
        let moveMask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
        globalMoveMonitor = NSEvent.addGlobalMonitorForEvents(matching: moveMask) { [weak self] event in
            DispatchQueue.main.async {
                self?.handleMouseEvent(event)
            }
        }
    }

    private func stopGlobalMoveMonitor() {
        if let globalMoveMonitor {
            NSEvent.removeMonitor(globalMoveMonitor)
            self.globalMoveMonitor = nil
        }
    }

    private func shouldRunGlobalMoveMonitor() -> Bool {
        if dragInteraction != nil || pendingMoveInteraction != nil { return true }
        return model.state.visible && panel.isVisible
    }

    func publishScreenMetrics() {
        eventSink([
            "type": "screen-metrics",
            "screens": AgentIslandScreenMetricsProvider.allMetrics(),
        ])
    }

    private func scheduleScreenMetricsPublish() {
        screenMetricsTimer?.invalidate()
        screenMetricsTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.screenMetricsTimer = nil
            self.publishScreenMetrics()
        }
        RunLoop.main.add(screenMetricsTimer!, forMode: .common)
    }

    private func startInteractionPoller() {
        if interactionPollTimer != nil { return }
        interactionPollTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            self?.pollPointerInteraction()
        }
        RunLoop.main.add(interactionPollTimer!, forMode: .common)
    }

    private func refreshInteractionPoller() {
        refreshGlobalMoveMonitor()
        if dragInteraction != nil || pendingMoveInteraction != nil {
            startInteractionPoller()
        } else {
            stopInteractionPoller(resetCursor: false)
        }
    }

    private func stopInteractionPoller(resetCursor: Bool = true) {
        interactionPollTimer?.invalidate()
        interactionPollTimer = nil
        guard resetCursor else { return }
        popPushedCursor()
        if activeCursorKind != .system {
            PanelCursorKind.system.set()
            activeCursorKind = .system
        }
    }

    private func pollPointerInteraction() {
        guard model.state.visible, panel.isVisible else { return }
        let screenPoint = NSEvent.mouseLocation
        let leftMouseDown = (NSEvent.pressedMouseButtons & 1) == 1

        if dragInteraction != nil {
            updateCursor(for: .outside, screenPoint: screenPoint)
            if leftMouseDown { continueDrag(screenPoint: screenPoint) }
            else { finishDrag(screenPoint: screenPoint) }
            return
        }

        if let pendingMoveInteraction {
            if leftMouseDown {
                if shouldPromotePendingMove(interaction: pendingMoveInteraction, screenPoint: screenPoint) {
                    activateDragInteraction(pendingMoveInteraction, screenPoint: screenPoint)
                    continueDrag(screenPoint: screenPoint, interaction: pendingMoveInteraction)
                }
            } else {
                finishPendingMove(screenPoint: screenPoint)
            }
            return
        }
    }

    private func handleGlobalMouseDown(event: NSEvent) {
        let screenPoint = NSEvent.mouseLocation
        if dragInteraction != nil {
            handleMouseMoved(screenPoint: screenPoint, force: true)
            return
        }
        let hit = hitTestInteraction(screenPoint: screenPoint)
        if hit == .outside {
            guard model.state.visible, panel.isVisible else { return }
            if !containsAnyPanel(screenPoint) {
                eventSink(["type": "outside-click"])
            }
            emitHover(menuBar: false, panel: false)
            return
        }
        handleMouseMoved(screenPoint: screenPoint, hit: hit, force: true)
        if event.type == .leftMouseDown {
            _ = beginDragInteraction(screenPoint: screenPoint, hit: hit)
        }
    }

    private func handleMouseEvent(_ event: NSEvent) {
        if event.type == .leftMouseDragged {
            handleMouseDragged(event: event)
            return
        }
        handleMouseMoved(screenPoint: NSEvent.mouseLocation)
    }

    private func handleMouseDown(event: NSEvent) {
        let screenPoint = NSEvent.mouseLocation
        if dragInteraction != nil {
            handleMouseMoved(screenPoint: screenPoint, force: true)
            return
        }
        let hit = hitTestInteraction(screenPoint: screenPoint)
        if hit == .outside {
            guard model.state.visible, panel.isVisible else { return }
            if !containsAnyPanel(screenPoint) {
                eventSink(["type": "outside-click"])
            }
            emitHover(menuBar: false, panel: false)
            return
        }
        if event.type == .leftMouseDown {
            _ = beginDragInteraction(screenPoint: screenPoint, hit: hit)
        }
        handleMouseMoved(screenPoint: screenPoint, hit: hit, force: true)
    }

    private func handleMouseDragged(event: NSEvent) {
        if let pendingMoveInteraction {
            let screenPoint = NSEvent.mouseLocation
            if shouldPromotePendingMove(interaction: pendingMoveInteraction, screenPoint: screenPoint) {
                activateDragInteraction(pendingMoveInteraction, screenPoint: screenPoint)
                continueDrag(screenPoint: screenPoint, interaction: pendingMoveInteraction)
            } else {
                handleMouseMoved(screenPoint: screenPoint)
            }
            return
        }
        guard let interaction = dragInteraction else {
            handleMouseMoved(screenPoint: NSEvent.mouseLocation)
            return
        }
        continueDrag(screenPoint: NSEvent.mouseLocation, interaction: interaction)
    }

    private func continueDrag(screenPoint: NSPoint) {
        guard let interaction = dragInteraction else {
            handleMouseMoved(screenPoint: screenPoint)
            return
        }
        continueDrag(screenPoint: screenPoint, interaction: interaction)
    }

    private func continueDrag(screenPoint: NSPoint, interaction: PanelDragInteraction) {
        guard didApplyDragLayout || screenPoint.x != interaction.startMouseX else { return }
        pushDragCursor(for: interaction)
        let nextFrame: NSRect
        let contentWidth: CGFloat
        switch interaction.mode {
        case .move:
            var frame = interaction.startFrame
            let desiredCenter = interaction.startFrame.midX + screenPoint.x - interaction.startMouseX
            let tentativeCenter = snappedConstrainedCenterX(desiredCenter, contentWidth: interaction.startContentWidth)
            contentWidth = constrainedContentWidth(
                interaction.startContentWidth,
                expanded: interaction.startLayout.expanded,
                fixedCenterX: tentativeCenter
            )
            frame.size.width = contentWidth + interaction.startLayout.carrierInset * 2
            frame.origin.x = snappedConstrainedCenterX(desiredCenter, contentWidth: contentWidth) - frame.width / 2
            nextFrame = frame
        case .resizeRight:
            let delta = screenPoint.x - interaction.startMouseX
            contentWidth = constrainedContentWidth(
                interaction.startContentWidth + delta * 2,
                expanded: interaction.startLayout.expanded,
                fixedCenterX: interaction.startFrame.midX
            )
            nextFrame = centeredFrameForResize(contentWidth: contentWidth, inset: interaction.startLayout.carrierInset, startFrame: interaction.startFrame)
        case .resizeLeft:
            let delta = interaction.startMouseX - screenPoint.x
            contentWidth = constrainedContentWidth(
                interaction.startContentWidth + delta * 2,
                expanded: interaction.startLayout.expanded,
                fixedCenterX: interaction.startFrame.midX
            )
            nextFrame = centeredFrameForResize(contentWidth: contentWidth, inset: interaction.startLayout.carrierInset, startFrame: interaction.startFrame)
        }
        let nextSnapMode = compactWidthSnapMode(contentWidth: contentWidth, interaction: interaction)
        let shouldAnimateSnap = (lastInteractiveSnapMode == .hidden && nextSnapMode == .basic) || (lastInteractiveSnapMode == .basic && nextSnapMode == .hidden)
        didApplyDragLayout = true
        applyInteractiveFrame(nextFrame, animatedSnap: shouldAnimateSnap)
        lastInteractiveSnapMode = nextSnapMode
        emitLayoutPreference(frame: nextFrame, contentWidth: contentWidth, force: false, snapCenter: interaction.mode == .move)
    }

    private func handleMouseUp(event: NSEvent) {
        if pendingMoveInteraction != nil {
            finishPendingMove(screenPoint: NSEvent.mouseLocation)
            return
        }
        finishDrag(screenPoint: NSEvent.mouseLocation)
    }

    private func finishDrag(screenPoint: NSPoint) {
        guard let interaction = dragInteraction else { return }
        let shouldPersistLayout = didApplyDragLayout
        dragInteraction = nil
        didApplyDragLayout = false
        model.layoutDragActive = false
        model.layoutDragMode = nil
        lastInteractiveSnapMode = .free
        popPushedCursor()
        eventSink(["type": "drag", "active": false])
        if shouldPersistLayout {
            emitLayoutPreference(frame: panel.frame, contentWidth: displayedContentWidth(), force: true, snapCenter: interaction.mode == .move)
        }
        handleMouseMoved(screenPoint: screenPoint, force: true)
        replayDeferredInteractionUpdateIfNeeded(preservingCurrentPanelFrame: shouldPersistLayout)
    }

    private func finishPendingMove(screenPoint: NSPoint) {
        guard let interaction = pendingMoveInteraction else { return }
        pendingMoveInteraction = nil
        if shouldTreatAsCompactClick(interaction: interaction, screenPoint: screenPoint) {
            eventSink(["type": "expand"])
        } else if shouldTreatAsCompactCollapseClick(interaction: interaction, screenPoint: screenPoint) {
            eventSink(["type": "collapse"])
        }
        handleMouseMoved(screenPoint: screenPoint, force: true)
        replayDeferredInteractionUpdateIfNeeded()
    }

    private func beginDragInteraction(screenPoint: NSPoint, hit: PanelPointerHit) -> Bool {
        guard dragInteraction == nil, pendingMoveInteraction == nil else { return false }
        guard let interaction = dragInteractionForMouseDown(screenPoint: screenPoint, hit: hit) else { return false }
        if interaction.mode == .move {
            pendingMoveInteraction = interaction
            deferredInteractionUpdate = nil
            emitHover(menuBar: false, panel: false)
            refreshInteractionPoller()
            return true
        }
        activateDragInteraction(interaction, screenPoint: screenPoint)
        return true
    }

    private func activateDragInteraction(_ interaction: PanelDragInteraction, screenPoint: NSPoint) {
        pendingMoveInteraction = nil
        dragInteraction = interaction
        didApplyDragLayout = false
        model.layoutDragActive = true
        model.layoutDragMode = interaction.mode.eventName
        lastInteractiveSnapMode = compactWidthSnapMode(contentWidth: interaction.startContentWidth, interaction: interaction)
        cancelPendingCarrierFrame()
        pushDragCursor(for: interaction)
        refreshInteractionPoller()
        eventSink(["type": "drag", "active": true, "mode": interaction.mode.eventName])
    }

    private func dragInteractionForMouseDown(screenPoint: NSPoint, hit: PanelPointerHit? = nil) -> PanelDragInteraction? {
        guard model.state.visible, panel.isVisible else { return nil }
        let frame = centeredFrameForResize(contentWidth: lastLayout.width, inset: lastLayout.carrierInset, startFrame: panel.frame)
        let resolvedHit = hit ?? hitTestInteraction(screenPoint: screenPoint)
        if let resizeMode = resolvedHit.resizeMode {
            let contentWidth = constrainedContentWidth(lastLayout.width, expanded: lastLayout.expanded)
            return PanelDragInteraction(mode: resizeMode, startMouseX: screenPoint.x, startMouseY: screenPoint.y, startFrame: frame, startLayout: lastLayout, startContentWidth: contentWidth)
        }
        guard resolvedHit == .menuBar else { return nil }
        if lastLayout.expanded {
            let visualRect = visualIslandRect(frame: frame, layout: lastLayout)
            if screenPoint.x >= visualRect.maxX - AgentIslandGeometryConstants.compactCollapseTrailingReservedWidth {
                return nil
            }
        }
        let contentWidth = currentContentWidth(frame: frame, layout: lastLayout)
        return PanelDragInteraction(mode: .move, startMouseX: screenPoint.x, startMouseY: screenPoint.y, startFrame: frame, startLayout: lastLayout, startContentWidth: contentWidth)
    }

    private func shouldTreatAsCompactClick(interaction: PanelDragInteraction, screenPoint: NSPoint) -> Bool {
        guard interaction.mode == .move, !interaction.startLayout.expanded else { return false }
        return isClickWithoutDrag(interaction: interaction, screenPoint: screenPoint)
    }

    private func shouldTreatAsCompactCollapseClick(interaction: PanelDragInteraction, screenPoint: NSPoint) -> Bool {
        guard interaction.mode == .move, interaction.startLayout.expanded else { return false }
        guard isClickWithoutDrag(interaction: interaction, screenPoint: screenPoint) else { return false }
        let layout = interaction.startLayout
        let footprintWidth = lastCompactIslandWidth ?? (layout.hasHardwareNotch ? max(1, layout.notchWidth) : AgentIslandGeometryConstants.compactIslandBaseWidth)
        let centerX = interaction.startFrame.midX
        let clickX = interaction.startMouseX
        guard clickX >= centerX - footprintWidth / 2 && clickX <= centerX + footprintWidth / 2 else { return false }
        return clickX < centerX + layout.width / 2 - AgentIslandGeometryConstants.compactCollapseTrailingReservedWidth
    }

    private func isClickWithoutDrag(interaction: PanelDragInteraction, screenPoint: NSPoint) -> Bool {
        abs(screenPoint.x - interaction.startMouseX) <= AgentIslandGeometryConstants.agentIslandClickDragTolerance
            && abs(screenPoint.y - interaction.startMouseY) <= AgentIslandGeometryConstants.agentIslandClickDragTolerance
    }

    private func rememberLayout(_ layout: AgentIslandLayout) {
        lastLayout = layout
        if !layout.expanded, layout.width > 0 {
            lastCompactIslandWidth = layout.width
        }
    }

    private func shouldPromotePendingMove(interaction: PanelDragInteraction, screenPoint: NSPoint) -> Bool {
        abs(screenPoint.x - interaction.startMouseX) > AgentIslandGeometryConstants.agentIslandClickDragTolerance
            || abs(screenPoint.y - interaction.startMouseY) > AgentIslandGeometryConstants.agentIslandClickDragTolerance
    }

    private func visualIslandRect(frame: NSRect, layout: AgentIslandLayout) -> NSRect {
        NSRect(x: frame.midX - layout.width / 2, y: frame.maxY - layout.height, width: layout.width, height: layout.height)
    }

    private func visualIslandHitRect(frame: NSRect, layout: AgentIslandLayout) -> NSRect {
        let rect = visualIslandRect(frame: frame, layout: layout)
        return NSRect(x: rect.minX - layout.topExtension, y: rect.minY, width: rect.width + layout.topExtension * 2, height: rect.height)
    }

    private func centeredFrameForResize(contentWidth: CGFloat, inset: CGFloat, startFrame: NSRect) -> NSRect {
        var frame = startFrame
        frame.size.width = contentWidth + inset * 2
        frame.origin.x = startFrame.midX - frame.width / 2
        return frame
    }

    private func applyInteractiveFrame(_ frame: NSRect, animatedSnap: Bool = false) {
        if animatedSnap {
            animateCompactSnapFrame(frame)
        } else if !isActiveSnapAnimationTarget(frame) {
            panel.setFrame(frame, display: true)
        }
        lastCocoaFrame = frame
        let hardwareNotchLayoutEnabled = isHardwareNotchLayoutEnabled(frame: frame, expanded: lastLayout.expanded)
        rememberLayout(AgentIslandLayout.compute(
            state: model.state,
            availableFrameWidth: frame.width,
            locallyHovered: model.locallyHovered,
            notchBaselineHeight: model.notchBaselineHeight,
            screenMetrics: model.screenMetrics,
            hardwareNotchLayoutEnabled: hardwareNotchLayoutEnabled,
            preferredContentWidth: currentContentWidth(frame: frame, layout: lastLayout)
        ))
        let nextContentWidth = currentContentWidth(frame: frame, layout: lastLayout)
        if animatedSnap {
            beginCompactSnapLayoutAnimation()
            withAnimation(.spring(response: 0.18, dampingFraction: 0.76)) {
                model.carrierWidth = frame.width
                model.preferredContentWidth = nextContentWidth
            }
        } else {
            model.carrierWidth = frame.width
            model.preferredContentWidth = nextContentWidth
        }
        model.hardwareNotchLayoutEnabled = hardwareNotchLayoutEnabled
    }

    private func animateCompactSnapFrame(_ frame: NSRect) {
        activeSnapAnimationTargetFrame = frame
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.18, 0.95, 0.22, 1.0)
            panel.animator().setFrame(frame, display: true)
        }
    }

    private func beginCompactSnapLayoutAnimation() {
        snapAnimationGeneration += 1
        let generation = snapAnimationGeneration
        model.layoutSnapAnimating = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.20) { [weak self] in
            guard let self, self.snapAnimationGeneration == generation else { return }
            self.model.layoutSnapAnimating = false
            self.activeSnapAnimationTargetFrame = nil
        }
    }

    private func isActiveSnapAnimationTarget(_ frame: NSRect) -> Bool {
        guard let target = activeSnapAnimationTargetFrame, model.layoutSnapAnimating else { return false }
        return abs(target.minX - frame.minX) < 0.5 && abs(target.minY - frame.minY) < 0.5
            && abs(target.width - frame.width) < 0.5 && abs(target.height - frame.height) < 0.5
    }

    private func displayedContentWidth() -> CGFloat {
        constrainedContentWidth(lastLayout.width, expanded: lastLayout.expanded, fixedCenterX: panel.frame.midX)
    }

    private func currentContentWidth(frame: NSRect, layout: AgentIslandLayout) -> CGFloat {
        constrainedContentWidth(frame.width - layout.carrierInset * 2, expanded: layout.expanded, fixedCenterX: frame.midX)
    }

    private func isHardwareNotchLayoutEnabled(
        frame: NSRect,
        expanded: Bool,
        screenMetrics: AgentIslandScreenMetrics? = nil,
        screen: NSScreen? = nil
    ) -> Bool {
        isHardwareNotchLayoutEnabled(expanded: expanded, centerX: frame.midX, screenMetrics: screenMetrics, screen: screen)
    }

    private func isHardwareNotchLayoutEnabled(
        expanded: Bool,
        centerX: CGFloat?,
        screenMetrics: AgentIslandScreenMetrics? = nil,
        screen: NSScreen? = nil
    ) -> Bool {
        let metrics = screenMetrics ?? model.screenMetrics
        guard metrics.hasNotch, let centerX else { return false }
        let screenCenterX = screen?.frame.midX ?? CGFloat(metrics.frame.x + metrics.frame.width / 2)
        return abs(centerX - screenCenterX) <= AgentIslandGeometryConstants.hardwareNotchCenterTolerance
    }

    private func compactWidthSnapMode(contentWidth: CGFloat, interaction: PanelDragInteraction) -> CompactWidthSnapMode {
        guard interaction.mode != .move,
              !interaction.startLayout.expanded,
              isHardwareNotchLayoutEnabled(frame: interaction.startFrame, expanded: interaction.startLayout.expanded) else {
            return .free
        }
        let maxWidth = maximumContentWidth(expanded: false, fixedCenterX: interaction.startFrame.midX)
        let hiddenWidth = min(maxWidth, max(1, CGFloat(model.screenMetrics.notchWidth)))
        let basicWidth = min(maxWidth, max(hiddenWidth, AgentIslandLayout.defaultCompactWidth(hasSession: model.state.totalCount > 0, screenMetrics: model.screenMetrics, compactBadgeWidth: compactBadgeWidth)))
        guard basicWidth - hiddenWidth > 8 else { return .hidden }
        if abs(contentWidth - hiddenWidth) <= AgentIslandGeometryConstants.compactWidthSnapTolerance { return .hidden }
        if abs(contentWidth - basicWidth) <= AgentIslandGeometryConstants.compactWidthSnapTolerance { return .basic }
        return .free
    }

    private func constrainedContentWidth(_ desiredWidth: CGFloat, expanded: Bool, fixedCenterX: CGFloat? = nil) -> CGFloat {
        let maxWidth = maximumContentWidth(expanded: expanded, fixedCenterX: fixedCenterX)
        let hwNotch = isHardwareNotchLayoutEnabled(expanded: expanded, centerX: fixedCenterX)
        let minWidth = min(minContentWidth(expanded: expanded, hardwareNotchLayoutEnabled: hwNotch), maxWidth)
        let clampedWidth = min(maxWidth, max(minWidth, desiredWidth))
        guard !expanded, hwNotch, model.screenMetrics.hasNotch else { return clampedWidth }
        return AgentIslandLayout.snappedCompactHardwareWidth(
            desiredWidth: desiredWidth,
            clampedWidth: clampedWidth,
            maxWidth: maxWidth,
            hasSession: model.state.totalCount > 0,
            screenMetrics: model.screenMetrics,
            compactBadgeWidth: compactBadgeWidth
        )
    }

    private func maximumContentWidth(expanded: Bool, fixedCenterX: CGFloat? = nil) -> CGFloat {
        guard let screen = currentScreen() else { return AgentIslandGeometryConstants.expandedIslandMaxContentWidth }
        var maxWidth = min(AgentIslandGeometryConstants.expandedIslandMaxContentWidth, max(1, screen.frame.width - AgentIslandGeometryConstants.expandedIslandScreenEdgeGutter))
        if let fixedCenterX {
            let sideAllowance = max(0, min(fixedCenterX - screen.frame.minX, screen.frame.maxX - fixedCenterX))
            let fixedCenterMaxWidth = max(1, sideAllowance * 2 - AgentIslandGeometryConstants.expandedIslandCarrierExpandedInset * 2)
            maxWidth = min(maxWidth, fixedCenterMaxWidth)
        }
        return maxWidth
    }

    private var compactBadgeWidth: CGFloat {
        guard model.hardwareNotchLayoutEnabled, model.screenMetrics.hasNotch, model.state.totalCount > 0 else { return 0 }
        return PillBadge.intrinsicWidth(pillSnapshot: model.state.pillSnapshot, compact: true)
    }

    private func persistedCompactContentWidth(_ contentWidth: CGFloat) -> CGFloat {
        guard !lastLayout.expanded, model.hardwareNotchLayoutEnabled, model.screenMetrics.hasNotch else { return contentWidth }
        let hasSession = model.state.totalCount > 0
        let badgeAwareBasicWidth = AgentIslandLayout.defaultCompactWidth(hasSession: hasSession, screenMetrics: model.screenMetrics, compactBadgeWidth: compactBadgeWidth)
        guard abs(contentWidth - badgeAwareBasicWidth) <= AgentIslandGeometryConstants.compactWidthSnapTolerance else { return contentWidth }
        return AgentIslandLayout.defaultCompactWidth(hasSession: hasSession, screenMetrics: model.screenMetrics)
    }

    private func minContentWidth(expanded: Bool, hardwareNotchLayoutEnabled: Bool) -> CGFloat {
        let metrics = hardwareNotchLayoutEnabled ? model.screenMetrics : model.screenMetrics.disablingHardwareNotchLayout()
        return AgentIslandLayout.minContentWidth(expanded: expanded, screenMetrics: metrics)
    }

    private func constrainedCenterX(_ desiredCenterX: CGFloat, contentWidth: CGFloat) -> CGFloat {
        guard let screen = currentScreen() else { return desiredCenterX }
        let expandedCarrierWidth = contentWidth + AgentIslandGeometryConstants.expandedIslandCarrierExpandedInset * 2
        let minCenter = screen.frame.minX + expandedCarrierWidth / 2
        let maxCenter = screen.frame.maxX - expandedCarrierWidth / 2
        if minCenter > maxCenter { return screen.frame.midX }
        return min(maxCenter, max(minCenter, desiredCenterX))
    }

    private func snappedConstrainedCenterX(_ desiredCenterX: CGFloat, contentWidth: CGFloat) -> CGFloat {
        guard let screen = currentScreen() else { return constrainedCenterX(desiredCenterX, contentWidth: contentWidth) }
        let constrained = constrainedCenterX(desiredCenterX, contentWidth: contentWidth)
        if AgentIslandScreenMetricsProvider.screenHasSystemIsland(screen) { return constrained }
        if abs(constrained - screen.frame.midX) <= AgentIslandGeometryConstants.expandedIslandCenterSnapDistance {
            return constrainedCenterX(screen.frame.midX, contentWidth: contentWidth)
        }
        return constrained
    }

    private func emitLayoutPreference(frame: NSRect, contentWidth: CGFloat, force: Bool, snapCenter: Bool = true) {
        let now = ProcessInfo.processInfo.systemUptime
        if !force && now - lastLayoutEmitTime < AgentIslandGeometryConstants.expandedIslandLayoutEmitInterval { return }
        lastLayoutEmitTime = now
        guard let screen = currentScreen(), screen.frame.width > 0 else { return }
        let centerX = snapCenter ? snappedConstrainedCenterX(frame.midX, contentWidth: contentWidth) : frame.midX
        let ratio = (centerX - screen.frame.minX) / screen.frame.width
        eventSink([
            "type": "layout",
            "displayId": AgentIslandScreenMetricsProvider.displayId(for: screen),
            "centerXRatio": Double(min(1, max(0, ratio))),
            "contentWidth": Double(persistedCompactContentWidth(constrainedContentWidth(contentWidth, expanded: lastLayout.expanded))),
            "expanded": lastLayout.expanded,
        ])
    }

    private func currentScreen() -> NSScreen? {
        if let lastCarrierFrame { return screenForFrame(lastCarrierFrame) }
        return panel.screen ?? NSScreen.main ?? NSScreen.screens.first
    }

    private func handleMouseMoved(screenPoint: NSPoint, force: Bool = false) {
        handleMouseMoved(screenPoint: screenPoint, hit: hitTestInteraction(screenPoint: screenPoint), force: force)
    }

    private func handleMouseMoved(screenPoint: NSPoint, hit: PanelPointerHit, force: Bool = false) {
        updateCursor(for: hit, screenPoint: screenPoint)
        guard dragInteraction == nil, pendingMoveInteraction == nil else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if !force && now - lastMoveTime < 0.016 { return }
        lastMoveTime = now
        if let zones = hoverZones(for: hit) {
            emitHover(menuBar: zones.menuBar, panel: zones.panel)
        } else {
            emitHover(menuBar: false, panel: false)
        }
    }

    private func pushDragCursor(for interaction: PanelDragInteraction) {
        let kind: PanelCursorKind
        switch interaction.mode {
        case .move:
            popPushedCursor()
            PanelCursorKind.system.set()
            activeCursorKind = .system
            return
        case .resizeLeft: kind = .frameResizeLeft
        case .resizeRight: kind = .frameResizeRight
        }
        kind.set()
        if pushedCursorKind == kind {
            activeCursorKind = kind
            return
        }
        popPushedCursor()
        kind.cursor.push()
        kind.set()
        pushedCursorKind = kind
        activeCursorKind = kind
    }

    private func popPushedCursor() {
        guard pushedCursorKind != nil else { return }
        NSCursor.pop()
        pushedCursorKind = nil
    }

    private func updateCursor(for hit: PanelPointerHit, screenPoint: NSPoint) {
        if let pushedCursorKind {
            pushedCursorKind.set()
            activeCursorKind = pushedCursorKind
            return
        }
        let kind: PanelCursorKind
        if let interaction = dragInteraction {
            switch interaction.mode {
            case .move: kind = .system
            case .resizeLeft: kind = .frameResizeLeft
            case .resizeRight: kind = .frameResizeRight
            }
        } else {
            switch hit {
            case .resizeLeft: kind = .frameResizeLeft
            case .resizeRight: kind = .frameResizeRight
            default: kind = .system
            }
        }
        if kind != .system || activeCursorKind != .system { kind.set() }
        if kind != activeCursorKind { activeCursorKind = kind }
    }

    private func hitTestInteraction(screenPoint: NSPoint) -> PanelPointerHit {
        guard model.state.visible, panel.isVisible else { return .outside }
        let hitRect = visualIslandHitRect(frame: panel.frame, layout: lastLayout)
        let screenTopY = currentScreen()?.frame.maxY ?? hitRect.maxY
        let topHitMaxY = max(hitRect.maxY, screenTopY) + AgentIslandGeometryConstants.agentIslandTopDragHitSlop
        guard screenPoint.y >= hitRect.minY, screenPoint.y <= topHitMaxY else { return .outside }
        let insideVisualX = screenPoint.x >= hitRect.minX && screenPoint.x <= hitRect.maxX
        if screenPoint.y > hitRect.maxY {
            return moveHitTestAboveVisualTop(screenPoint: screenPoint, hitRect: hitRect)
        }
        if model.state.visible && lastLayout.width > 0 {
            if isResizeHit(screenPoint: screenPoint, hitRect: hitRect, edge: .left) { return .resizeLeft }
            if isResizeHit(screenPoint: screenPoint, hitRect: hitRect, edge: .right) { return .resizeRight }
        }
        guard insideVisualX else { return .outside }
        let topOffset = hitRect.maxY - screenPoint.y
        if lastLayout.expanded {
            return topOffset <= lastLayout.menuBarZoneHeight ? .menuBar : .panel
        }
        return .menuBar
    }

    private func isResizeHit(screenPoint: NSPoint, hitRect: NSRect, edge: AgentIslandResizeEdge) -> Bool {
        let innerWidth = resizeInnerHitWidth(screenPoint: screenPoint, hitRect: hitRect)
        switch edge {
        case .left:
            return screenPoint.x >= hitRect.minX - AgentIslandGeometryConstants.expandedIslandResizeOuterHitWidth
                && screenPoint.x <= hitRect.minX + innerWidth
        case .right:
            return screenPoint.x >= hitRect.maxX - innerWidth
                && screenPoint.x <= hitRect.maxX + AgentIslandGeometryConstants.expandedIslandResizeOuterHitWidth
        }
    }

    private func resizeInnerHitWidth(screenPoint: NSPoint, hitRect: NSRect) -> CGFloat {
        guard lastLayout.expanded else { return AgentIslandGeometryConstants.compactIslandResizeHitWidth }
        let topHeight = min(hitRect.height, max(0, lastLayout.menuBarZoneHeight))
        if screenPoint.y >= hitRect.maxY - topHeight {
            return AgentIslandGeometryConstants.expandedIslandTopResizeInnerHitWidth
        }
        return AgentIslandGeometryConstants.expandedIslandPanelResizeInnerHitWidth
    }

    private func moveHitTestAboveVisualTop(screenPoint: NSPoint, hitRect: NSRect) -> PanelPointerHit {
        let inset = lastLayout.expanded ? AgentIslandGeometryConstants.expandedIslandTopResizeInnerHitWidth : AgentIslandGeometryConstants.compactIslandResizeHitWidth
        return (screenPoint.x >= hitRect.minX + inset && screenPoint.x <= hitRect.maxX - inset) ? .menuBar : .outside
    }

    private func hoverZones(for hit: PanelPointerHit) -> (menuBar: Bool, panel: Bool)? {
        switch hit {
        case .resizeLeft, .resizeRight: return lastLayout.expanded ? (false, true) : nil
        case .menuBar: return (true, false)
        case .panel: return (false, true)
        case .outside: return nil
        }
    }

    private func emitHover(menuBar: Bool, panel: Bool) {
        if menuBar == lastMenuBarHover && panel == lastPanelHover {
            refreshInteractionPoller()
            return
        }
        lastMenuBarHover = menuBar
        lastPanelHover = panel
        model.locallyHovered = menuBar || panel
        eventSink(["type": "hover", "menuBar": menuBar, "panel": panel])
        refreshInteractionPoller()
    }

    private func replayDeferredInteractionUpdateIfNeeded(preservingCurrentPanelFrame: Bool = false) {
        guard dragInteraction == nil, pendingMoveInteraction == nil else { return }
        guard let update = deferredInteractionUpdate else { return }
        deferredInteractionUpdate = nil
        let frame = preservingCurrentPanelFrame ? carrierFramePreservingCurrentPanel(from: update.frame) : update.frame
        apply(state: update.state, frame: frame, selectedFilter: update.filter, filterCounts: update.filterCounts, inspectedSession: update.inspected)
    }

    private func carrierFramePreservingCurrentPanel(from frame: AgentIslandCarrierFrame) -> AgentIslandCarrierFrame {
        guard let screen = currentScreen() ?? screenForFrame(frame) else { return frame }
        return AgentIslandCarrierFrame(
            x: Double(panel.frame.minX - screen.frame.minX) + frame.displayBounds.x,
            y: Double(screen.frame.maxY - panel.frame.maxY) + frame.displayBounds.y,
            width: Double(panel.frame.width),
            height: Double(panel.frame.height),
            displayId: frame.displayId,
            displayBounds: frame.displayBounds,
            contentWidth: Double(displayedContentWidth())
        )
    }

    private func scheduleCarrierFrame(_ frame: NSRect, after delay: TimeInterval) {
        if pendingCarrierFrame == frame && pendingCarrierFrameTimer != nil { return }
        cancelPendingCarrierFrame()
        pendingCarrierFrame = frame
        let timer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.pendingCarrierFrameTimer = nil
            guard let frame = self.pendingCarrierFrame else { return }
            self.pendingCarrierFrame = nil
            guard self.dragInteraction == nil else { return }
            self.setPanelFrame(frame, animated: true)
            self.lastCocoaFrame = frame
        }
        pendingCarrierFrameTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func cancelPendingCarrierFrame() {
        pendingCarrierFrameTimer?.invalidate()
        pendingCarrierFrameTimer = nil
        pendingCarrierFrame = nil
    }

    private func setPanelFrame(_ frame: NSRect, animated: Bool) {
        let contentFrame = NSRect(origin: .zero, size: frame.size)
        if contentRoot.frame.size != frame.size { contentRoot.frame = contentFrame }
        for subview in contentRoot.subviews where subview.frame != contentFrame {
            subview.frame = contentFrame
        }
        panel.setFrame(frame, display: false)
    }

    private func convertToCocoaFrame(_ frame: AgentIslandCarrierFrame, screen: NSScreen?, carrierHeight: CGFloat) -> NSRect {
        guard let screen else {
            return NSRect(x: frame.x, y: frame.y, width: frame.width, height: Double(carrierHeight))
        }
        let x = screen.frame.minX + CGFloat(frame.x - frame.displayBounds.x)
        let topOffset = CGFloat(frame.y - frame.displayBounds.y)
        let y = screen.frame.maxY - topOffset - carrierHeight
        return NSRect(x: x, y: y, width: frame.width, height: carrierHeight)
    }

    private func screenForFrame(_ frame: AgentIslandCarrierFrame) -> NSScreen? {
        NSScreen.screens.first { AgentIslandScreenMetricsProvider.displayId(for: $0) == frame.displayId }
            ?? NSScreen.screens.first { abs($0.frame.minX - CGFloat(frame.displayBounds.x)) < 1 && abs($0.frame.width - CGFloat(frame.displayBounds.width)) < 1 }
            ?? NSScreen.main
            ?? NSScreen.screens.first
    }
}

public final class AgentIslandDisplayControllerManager {
    private var controllers: [Int: AgentIslandController] = [:]
    public var onEvent: (([String: Any]) -> Void)?

    public init() {}

    public func apply(
        state: AgentIslandDisplayState,
        frames: [AgentIslandCarrierFrame],
        statesByDisplayId: [Int: AgentIslandDisplayState]? = nil,
        selectedFilter: AgentFilter,
        filterCounts: [AgentFilter: Int],
        inspectedSession: MonitoredSession?
    ) {
        let nextDisplayIds = Set(frames.map(\.displayId))
        for displayId in controllers.keys where !nextDisplayIds.contains(displayId) {
            controllers.removeValue(forKey: displayId)?.close()
        }
        for frame in frames {
            let stateForDisplay = statesByDisplayId?[frame.displayId] ?? state
            controller(for: frame.displayId).apply(
                state: stateForDisplay,
                frame: frame,
                selectedFilter: selectedFilter,
                filterCounts: filterCounts,
                inspectedSession: stateForDisplay.mode == "expanded" ? inspectedSession : nil
            )
        }
    }

    public func closeAll() {
        for controller in controllers.values {
            controller.close()
        }
        controllers.removeAll()
    }

    private func controller(for displayId: Int) -> AgentIslandController {
        if let existing = controllers[displayId] { return existing }
        let created = AgentIslandController(
            eventSink: { [weak self] payload in
                var next = payload
                next["displayId"] = displayId
                self?.onEvent?(next)
            },
            containsAnyPanel: { [weak self] point in
                self?.controllers.values.contains(where: { $0.contains(screenPoint: point) }) ?? false
            }
        )
        controllers[displayId] = created
        return created
    }
}
