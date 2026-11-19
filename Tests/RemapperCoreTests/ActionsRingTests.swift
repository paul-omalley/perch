import Foundation
import Testing
@testable import RemapperCore

// The Actions Ring (hold a button, flick towards a bubble, release to run it): slot choice from the pointer's offset,
// the hover ticks, and cancelling. Pure logic on a fake clock. Offsets are AppKit's: dy positive is up, slot 0 is
// centred at the top and the slots run clockwise.

@Suite struct ActionsRingTests {
    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)

    private func geometry(_ slots: Int) -> ActionsRingGeometry { ActionsRingGeometry(slotCount: slots) }

    /// The offset of a point `degrees` clockwise from straight up, `distance` points from the centre.
    private func offset(_ degrees: Double, distance: Double = 100) -> (dx: Double, dy: Double) {
        let radians = degrees * .pi / 180
        return (distance * sin(radians), distance * cos(radians))
    }

    private func slot(_ g: ActionsRingGeometry, degrees: Double, previous: Int? = nil) -> Int? {
        let o = offset(degrees)
        return g.slot(dx: o.dx, dy: o.dy, previous: previous)
    }

    /// A session on the defaults with the press well inside the screen, so the centre is the press.
    private func session(haptics: Bool = true, spec: ActionsRingSpec = .optionsPlusDefaults) -> ActionsRingSession {
        ActionsRingSession(spec: spec, press: CGPoint(x: 700, y: 450), visible: screen, startedAt: 0, haptics: haptics)
    }

    /// The pointer position for a point `degrees` clockwise from the top of a session's ring.
    private func point(_ s: ActionsRingSession, degrees: Double, distance: Double = 100) -> CGPoint {
        let o = offset(degrees, distance: distance)
        return CGPoint(x: s.centre.x + o.dx, y: s.centre.y + o.dy)
    }

    private func ticks(_ events: [ActionsRingEvent]) -> [Int] {
        events.compactMap { if case .tick(let waveform) = $0 { return waveform } else { return nil } }
    }

    // MARK: Slot choice

    @Test func slotZeroIsAtTheTop() {
        let g = geometry(8)
        #expect(g.slot(dx: 0, dy: 100, previous: nil) == 0)
        #expect(g.slot(dx: 100, dy: 0, previous: nil) == 2)
        #expect(g.slot(dx: 0, dy: -100, previous: nil) == 4)
        #expect(g.slot(dx: -100, dy: 0, previous: nil) == 6)
    }

    @Test func everySlotIsFoundAtItsOwnBubble() {
        for count in 1...8 {
            let g = geometry(count)
            for index in 0..<count {
                let b = g.bubbleCentre(index)
                #expect(g.slot(dx: Double(b.x), dy: Double(b.y), previous: nil) == index, "\(count) slots, slot \(index)")
            }
        }
    }

    @Test func deadZoneIsNoSlot() {
        let g = geometry(8)
        #expect(g.slot(dx: 10, dy: 10, previous: nil) == nil)
        #expect(g.slot(dx: 0, dy: 0, previous: 3) == nil)
        #expect(g.slot(dx: 0, dy: 27.9, previous: 0) == nil)
        #expect(g.slot(dx: 0, dy: 28.1, previous: nil) == 0)
    }

    @Test func noSlotsMeansNoSlot() {
        #expect(geometry(0).slot(dx: 0, dy: 100, previous: nil) == nil)
    }

    @Test func hysteresisHoldsTheSlot() {
        let g = geometry(8)
        // The 0/1 boundary is at 22.5 degrees. 3 degrees past it: still slot 0 when coming from slot 0.
        #expect(slot(g, degrees: 25.5, previous: 0) == 0)
        // 8 degrees past it: slot 1.
        #expect(slot(g, degrees: 30.5, previous: 0) == 1)
        // With no previous slot there is nothing to hold, so the plain boundary applies.
        #expect(slot(g, degrees: 25.5, previous: nil) == 1)
        // And back the other way: slot 1 holds 3 degrees short of the boundary, gives way at 8.
        #expect(slot(g, degrees: 19.5, previous: 1) == 1)
        #expect(slot(g, degrees: 14.5, previous: 1) == 0)
        // Across the top (the wrap at 360 degrees) it holds the same way: the 7/0 boundary is at 337.5.
        #expect(slot(g, degrees: 339.5, previous: 7) == 7)
        #expect(slot(g, degrees: 345.0, previous: 7) == 0)
        #expect(slot(g, degrees: 335.0, previous: 0) == 0)
        #expect(slot(g, degrees: 330.0, previous: 0) == 7)
    }

    @Test func fewerSlotsSpreadEvenly() {
        let g = geometry(3)
        for index in 0..<3 {
            let b = g.bubbleCentre(index)
            // Clockwise from the top, in degrees.
            var degrees = atan2(Double(b.x), Double(b.y)) * 180 / .pi
            if degrees < 0 { degrees += 360 }
            #expect(abs(degrees - Double(index) * 120) < 0.0001, "slot \(index) is at \(degrees)")
            #expect(abs(hypot(Double(b.x), Double(b.y)) - g.radius) < 0.0001)
        }
        // A bubble's own side of the ring picks it, with 120 degrees each.
        #expect(slot(g, degrees: 50) == 0)
        #expect(slot(g, degrees: 70) == 1)
        #expect(slot(g, degrees: 170) == 1)
        #expect(slot(g, degrees: 190) == 2)
        #expect(slot(g, degrees: 290) == 2)
        #expect(slot(g, degrees: 310) == 0)
    }

    @Test func bubblesRunClockwiseFromTheTop() {
        let g = geometry(8)
        let top = g.bubbleCentre(0), right = g.bubbleCentre(2), bottom = g.bubbleCentre(4), left = g.bubbleCentre(6)
        #expect(abs(top.x) < 0.0001 && abs(top.y - g.radius) < 0.0001)
        #expect(abs(right.x - g.radius) < 0.0001 && abs(right.y) < 0.0001)
        #expect(abs(bottom.x) < 0.0001 && abs(bottom.y + g.radius) < 0.0001)
        #expect(abs(left.x + g.radius) < 0.0001 && abs(left.y) < 0.0001)
    }

    // MARK: Ticks

    @Test func oneTickPerSlotChange() {
        var s = session()
        let into0 = s.move(to: point(s, degrees: 0), at: 0.10)
        #expect(into0 == [.highlight(0), .tick(waveform: 4)])
        // Wiggling within slot 0 is not a change: nothing at all.
        #expect(s.move(to: point(s, degrees: 8), at: 0.20).isEmpty)
        #expect(s.move(to: point(s, degrees: -8), at: 0.30).isEmpty)
        let into1 = s.move(to: point(s, degrees: 45), at: 0.40)
        #expect(into1 == [.highlight(1), .tick(waveform: 4)])
        #expect(s.highlighted == 1)
        #expect(ticks(into0) + ticks(into1) == [4, 4])
    }

    @Test func leavingToTheDeadZoneHighlightsNothingWithoutATick() {
        var s = session()
        _ = s.move(to: point(s, degrees: 90), at: 0.10)
        let events = s.move(to: s.centre, at: 0.50)
        #expect(events == [.highlight(nil)])
        #expect(s.highlighted == nil)
        // Coming back out into a slot ticks again (a change to a non-nil slot).
        #expect(ticks(s.move(to: point(s, degrees: 90), at: 0.90)) == [4])
    }

    @Test func noTickInsideTheGap() {
        var s = session()
        let first = s.move(to: point(s, degrees: 0), at: 1.000)
        let second = s.move(to: point(s, degrees: 45), at: 1.010)
        #expect(ticks(first) == [4])
        // The change 10 ms later still highlights, but stays quiet.
        #expect(second == [.highlight(1)])
        #expect(s.highlighted == 1)
        #expect(ActionsRingHaptics.minimumGap == 0.03)
        #expect(ActionsRingHaptics.hoverWaveform == 4)
    }

    @Test func aTickIsAllowedOnceTheGapHasPassed() {
        var s = session()
        _ = s.move(to: point(s, degrees: 0), at: 1.000)
        // Quiet inside the gap, and a quiet change does not restart the gap.
        #expect(ticks(s.move(to: point(s, degrees: 45), at: 1.010)).isEmpty)
        #expect(ticks(s.move(to: point(s, degrees: 90), at: 1.031)) == [4])
        #expect(ticks(s.move(to: point(s, degrees: 135), at: 1.040)).isEmpty)
    }

    @Test func noTickWithoutHaptics() {
        var s = session(haptics: false)
        let into0 = s.move(to: point(s, degrees: 0), at: 0.10)
        let into1 = s.move(to: point(s, degrees: 45), at: 0.50)
        #expect(into0 == [.highlight(0)])
        #expect(into1 == [.highlight(1)])
        #expect(s.highlighted == 1)
    }

    // MARK: Release

    @Test func releaseInTheCentreCancels() {
        var s = session()
        _ = s.move(to: point(s, degrees: 90), at: 0.10)
        _ = s.move(to: s.centre, at: 0.50)
        #expect(s.release() == .cancelled)
    }

    @Test func releaseWithoutMovingCancels() {
        var s = session()
        #expect(s.release() == .cancelled)
    }

    @Test func releaseOnEmptySlotCancels() {
        var slots = ActionsRingSpec.optionsPlusDefaults.slots
        slots[2] = ActionSpec(.none)
        var s = session(spec: ActionsRingSpec(slots: slots))
        _ = s.move(to: point(s, degrees: 90), at: 0.10)
        #expect(s.highlighted == 2)
        #expect(s.release() == .cancelled)
    }

    @Test func releaseRunsTheSlot() throws {
        var s = session()
        _ = s.move(to: point(s, degrees: 45), at: 0.10)
        let copy = try #require(ActionCatalog.entry("copy")?.spec)
        #expect(s.release() == .run(slot: 1, action: copy))
        #expect(copy == ActionSpec(.shortcut, keyCode: 8, modifiers: ["command"]))
    }

    @Test func interruptCancels() {
        var s = session()
        _ = s.move(to: point(s, degrees: 45), at: 0.10)
        s.interrupt()
        // Nothing moves a cancelled session, and release cancels even though it was on a slot.
        #expect(s.move(to: point(s, degrees: 90), at: 0.50).isEmpty)
        #expect(s.release() == .cancelled)
    }

    // MARK: Placement

    @Test func centreIsThePressWhenThereIsRoom() {
        let s = session()
        #expect(s.centre == CGPoint(x: 700, y: 450))
    }

    @Test func centreClampedAtTheScreenEdge() {
        let g = geometry(8)
        let margin = g.radius + 40
        let corner = g.centre(press: CGPoint(x: 5, y: 5), visible: screen)
        #expect(Double(corner.x) >= margin - 0.0001 && Double(corner.y) >= margin - 0.0001)
        #expect(Double(corner.x) <= margin + 0.0001 && Double(corner.y) <= margin + 0.0001)
        let far = g.centre(press: CGPoint(x: 1435, y: 897), visible: screen)
        #expect(Double(screen.maxX - far.x) >= margin - 0.0001 && Double(screen.maxY - far.y) >= margin - 0.0001)
        // Every bubble, plus the 40 points around it, is inside the visible frame.
        for index in 0..<8 {
            for centre in [corner, far] {
                let b = g.bubbleCentre(index)
                #expect(Double(centre.x + b.x) - 40 >= screen.minX - 0.0001)
                #expect(Double(centre.x + b.x) + 40 <= screen.maxX + 0.0001)
                #expect(Double(centre.y + b.y) - 40 >= screen.minY - 0.0001)
                #expect(Double(centre.y + b.y) + 40 <= screen.maxY + 0.0001)
            }
        }
    }

    @Test func centreClampsWithinAnOffsetScreen() {
        // A second display to the left and below the main one: its frame does not start at the origin.
        let side = CGRect(x: -1920, y: -200, width: 1920, height: 1080)
        let g = geometry(8)
        let c = g.centre(press: CGPoint(x: -1915, y: -195), visible: side)
        #expect(abs(Double(c.x) - (-1920 + 150)) < 0.0001)
        #expect(abs(Double(c.y) - (-200 + 150)) < 0.0001)
        // A press inside the safe area is left where it is.
        #expect(g.centre(press: CGPoint(x: -900, y: 300), visible: side) == CGPoint(x: -900, y: 300))
    }

    @Test func centreOfAFrameTooSmallToFitIsItsMiddle() {
        let tiny = CGRect(x: 0, y: 0, width: 200, height: 200)
        let c = geometry(8).centre(press: CGPoint(x: 10, y: 10), visible: tiny)
        #expect(c == CGPoint(x: 100, y: 100))
    }

    @Test func clampedRingStartsNeutral() {
        // A press at the corner: the ring is drawn at (150, 150), but the choice is made from where the pointer is
        // pressed, so a pointer that has not travelled has chosen nothing.
        var s = ActionsRingSession(spec: .optionsPlusDefaults, press: CGPoint(x: 5, y: 5), visible: screen, startedAt: 0, haptics: true)
        #expect(s.centre == CGPoint(x: 150, y: 150))
        #expect(s.move(to: CGPoint(x: 6, y: 6), at: 0.10).isEmpty)
        #expect(s.highlighted == nil)
        #expect(s.release() == .cancelled)

        // The same on the bottom edge (the Dock strip), where the offset from the centre would be straight down.
        var dock = ActionsRingSession(spec: .optionsPlusDefaults, press: CGPoint(x: 700, y: 5), visible: screen, startedAt: 0, haptics: true)
        #expect(dock.move(to: CGPoint(x: 700, y: 6), at: 0.10).isEmpty)
        #expect(dock.release() == .cancelled)

        // Travelling 100 points straight up from the press chooses slot 0.
        var up = ActionsRingSession(spec: .optionsPlusDefaults, press: CGPoint(x: 5, y: 5), visible: screen, startedAt: 0, haptics: true)
        #expect(up.move(to: CGPoint(x: 6, y: 6), at: 0.10).isEmpty)
        #expect(up.move(to: CGPoint(x: 5, y: 105), at: 0.20) == [.highlight(0), .tick(waveform: 4)])
        #expect(up.highlighted == 0)
    }

    @Test func aClampedRingStillChoosesByDirectionOfTravel() throws {
        // Press near each corner and flick 100 points towards the screen's interior along the slot 0, 2, 4 and 6 axes.
        // The ring is drawn moved in from the corner, but the choice follows the travel.
        let defaults = ActionsRingSpec.optionsPlusDefaults
        let corners: [(press: CGPoint, axes: [(slot: Int, dx: Double, dy: Double)])] = [
            (CGPoint(x: 5, y: 5), [(0, 0, 100), (2, 100, 0)]),
            (CGPoint(x: 1435, y: 5), [(0, 0, 100), (6, -100, 0)]),
            (CGPoint(x: 5, y: 895), [(4, 0, -100), (2, 100, 0)]),
            (CGPoint(x: 1435, y: 895), [(4, 0, -100), (6, -100, 0)]),
        ]
        for corner in corners {
            for axis in corner.axes {
                var s = ActionsRingSession(spec: defaults, press: corner.press, visible: screen, startedAt: 0, haptics: true)
                #expect(s.centre != corner.press)
                _ = s.move(to: CGPoint(x: corner.press.x + axis.dx, y: corner.press.y + axis.dy), at: 0.10)
                #expect(s.highlighted == axis.slot, "press \(corner.press), slot \(axis.slot)")
                #expect(s.release() == .run(slot: axis.slot, action: defaults.slots[axis.slot]))
            }
        }
    }

    @Test func fewerSlotsNeedLessRoom() {
        // Three slots reach 110 points up but only about 55 down, so a press near the bottom edge may sit closer to it.
        let g = geometry(3)
        let c = g.centre(press: CGPoint(x: 700, y: 5), visible: screen)
        #expect(Double(c.y) < g.radius + 40)
        let lowest = (0..<3).map { Double(c.y + g.bubbleCentre($0).y) }.min() ?? 0
        #expect(abs(lowest - 40) < 0.0001)
    }

    // MARK: The spec

    @Test func defaultsAreTheEightCatalogueActions() {
        let spec = ActionsRingSpec.optionsPlusDefaults
        let ids = ["cut", "copy", "paste", "navForward", "navBack", "undo", "redo", "openFinder"]
        #expect(spec.slots.count == ActionsRingSpec.maxSlots)
        #expect(spec.slots == ids.compactMap { ActionCatalog.entry($0)?.spec })
        #expect(!spec.slots.contains { $0.kind == .none })
    }

    @Test func specRoundTripsAndCapsAtEight() throws {
        let spec = ActionsRingSpec.optionsPlusDefaults
        let data = try JSONEncoder().encode(spec)
        #expect(try JSONDecoder().decode(ActionsRingSpec.self, from: data) == spec)

        // Ten slots in a file decode to eight, keeping the first eight in order.
        let ten = (0..<10).map { ActionSpec(.shortcut, keyCode: $0, modifiers: ["command"]) }
        let json = try JSONEncoder().encode(["slots": ten])
        let decoded = try JSONDecoder().decode(ActionsRingSpec.self, from: json)
        #expect(decoded.slots.count == 8)
        #expect(decoded.slots == Array(ten.prefix(8)))

        // Fewer slots, with an empty one in the middle, are kept as they are.
        let some = [ActionSpec(.shortcut, keyCode: 8, modifiers: ["command"]), ActionSpec(.none)]
        let short = try JSONEncoder().encode(["slots": some])
        #expect(try JSONDecoder().decode(ActionsRingSpec.self, from: short).slots == some)
    }

    @Test func nestedHoldActionsAreNotAllowed() {
        // A ring slot runs on release, so anything that holds or branches on a press makes no sense there.
        #expect(!ActionsRingSpec.allowedInSlot(.gesture))
        #expect(!ActionsRingSpec.allowedInSlot(.press))
        #expect(!ActionsRingSpec.allowedInSlot(.passthrough))
        for kind in [ActionSpec.Kind.shortcut, .none, .system, .mouseClick, .media, .launch, .shell, .typeText, .scrollStep, .macro] {
            #expect(ActionsRingSpec.allowedInSlot(kind), "\(kind) should be allowed")
        }
    }

    /// The `ring` action kind arrives with the config work (Task 16). The moment it exists, a ring in a ring must be
    /// refused: this fails until `allowedInSlot` lists it, so that step cannot be forgotten.
    @Test func ringInsideARingIsNotAllowedOnceTheKindExists() {
        if let ring = ActionSpec.Kind(rawValue: "ring") {
            #expect(!ActionsRingSpec.allowedInSlot(ring))
        }
    }

    // MARK: The engine's hold (who owns the open ring) and how a slot runs

    private let ringButton = Trigger(.control, 0x1A0)
    private let otherButton = Trigger(.control, 0x53)

    @Test func aSecondPressWhileOpenIsIgnored() {
        var hold = ActionsRingHold()
        let first = hold.open(session(), owner: ringButton, device: .mxMaster4)
        let second = hold.open(session(spec: ActionsRingSpec(slots: [ActionSpec(.none)])), owner: otherButton, device: nil)
        #expect(first && !second)
        #expect(hold.owner == ringButton && hold.device == .mxMaster4)
        #expect(hold.session?.spec == .optionsPlusDefaults, "the second press replaced the open ring")
        // The second button's release does not close or run the first one's ring.
        let otherRelease = hold.release(owner: otherButton)
        #expect(otherRelease == nil)
        #expect(hold.isOpen)
    }

    @Test func releaseRunsTheHighlightedSlotAndCloses() {
        var hold = ActionsRingHold()
        let s = session()
        _ = hold.open(s, owner: ringButton, device: nil)
        _ = hold.move(to: point(s, degrees: 0), at: 1)
        let outcome = hold.release(owner: ringButton)
        #expect(outcome == .run(slot: 0, action: ActionsRingSpec.optionsPlusDefaults.slots[0]))
        #expect(!hold.isOpen)
        let again = hold.release(owner: ringButton)
        #expect(again == nil, "a ring runs once")
    }

    @Test func interruptingTheOwnerCancelsTheRelease() {
        // The device dropped mid-hold: releaseHeld interrupts, then releases. Nothing may run.
        var hold = ActionsRingHold()
        let s = session()
        _ = hold.open(s, owner: ringButton, device: .mxMaster4)
        _ = hold.move(to: point(s, degrees: 0), at: 1)
        let byOther = hold.interrupt(owner: otherButton)
        #expect(!byOther, "another control's interruption touched the ring")
        #expect(hold.session?.highlighted == 0)
        let byOwner = hold.interrupt(owner: ringButton)
        #expect(byOwner)
        let after = hold.move(to: point(s, degrees: 90), at: 2)
        #expect(after.isEmpty)
        let outcome = hold.release(owner: ringButton)
        #expect(outcome == .cancelled)
        #expect(!hold.isOpen)
    }

    @Test func movesOnlyCountWhileOpen() {
        var hold = ActionsRingHold()
        let closedMove = hold.move(to: CGPoint(x: 700, y: 600), at: 1)
        #expect(closedMove.isEmpty)
        let s = session()
        _ = hold.open(s, owner: ringButton, device: nil)
        let openMove = hold.move(to: point(s, degrees: 90), at: 1)
        #expect(openMove == [.highlight(2), .tick(waveform: ActionsRingHaptics.hoverWaveform)])
        let closed = hold.close()
        let closedAgain = hold.close()
        #expect(closed && !closedAgain, "closing twice says it was already closed")
        let lateMove = hold.move(to: point(s, degrees: 180), at: 2)
        #expect(lateMove.isEmpty)
    }

    @Test func aSlotRunsOnceAndNeverStartsAHold() {
        // Hold-style kinds would begin a hold that nothing ends, so a slot runs them as one toggle.
        for kind in [ActionSpec.Kind.effects, .pointerSpeed, .scrollMode] {
            for mode in [ActivationMode.hold, .toggle, nil] {
                #expect(ActionsRingSpec.oneShot(ActionSpec(kind, mode: mode))?.mode == .toggle, "\(kind) \(String(describing: mode))")
            }
        }
        // An empty slot, and anything a slot may not hold, does nothing.
        for kind in [ActionSpec.Kind.none, .passthrough, .gesture, .press, .ring] {
            #expect(ActionsRingSpec.oneShot(ActionSpec(kind)) == nil, "\(kind)")
        }
        // The rest run as they are.
        let paste = ActionSpec(.shortcut, keyCode: 9, modifiers: ["cmd"])
        #expect(ActionsRingSpec.oneShot(paste) == paste)
        #expect(ActionsRingSpec.oneShot(ActionSpec(.macro))?.kind == .macro)
    }
    @Test func theMagnifierRunsAsATogglePressInASlot() {
        // "ringLens" is a held action: run as one press and release it would open and close the lens at once, so it becomes the toggle.
        let lens = ActionsRingSpec.oneShot(ActionSpec(.system, systemAction: "ringLens"))
        #expect(lens?.kind == .system && lens?.systemAction == "ringLensToggle")
        #expect(ActionsRingSpec.oneShot(ActionSpec(.system, systemAction: "ringLensToggle"))?.systemAction == "ringLensToggle")
        #expect(ActionsRingSpec.oneShot(ActionSpec(.system, systemAction: "missionControl"))?.systemAction == "missionControl")
        // The catalogue's own magnifier entry (the hold one) works from a ring slot.
        let entry = ActionCatalog.entry("ringLens")?.spec
        #expect(entry.flatMap(ActionsRingSpec.oneShot)?.systemAction == "ringLensToggle")
    }

    // MARK: Haptics setting

    @Test func hoverTicksNeedAMouseWithHapticsThatIsNotTurnedOff() {
        // Capable, and nothing says off: ticks.
        #expect(ActionsRingHaptics.ticksAllowed(deviceHasHaptics: true, deviceReports: nil, setting: nil))
        #expect(ActionsRingHaptics.ticksAllowed(deviceHasHaptics: true, deviceReports: true, setting: true))
        // The mouse says its haptics are off, or the Devices page setting does: no ticks.
        #expect(!ActionsRingHaptics.ticksAllowed(deviceHasHaptics: true, deviceReports: false, setting: nil))
        #expect(!ActionsRingHaptics.ticksAllowed(deviceHasHaptics: true, deviceReports: nil, setting: false))
        #expect(!ActionsRingHaptics.ticksAllowed(deviceHasHaptics: true, deviceReports: true, setting: false))
        // A device without haptics never ticks, whatever the setting says.
        #expect(!ActionsRingHaptics.ticksAllowed(deviceHasHaptics: false, deviceReports: true, setting: true))
    }
    // MARK: Which triggers can hold a ring

    @Test func aRingNeedsAControlThatIsHeld() {
        // Buttons and the Logitech controls are held: a ring can open from them.
        #expect(ActionsRingSpec.canOpen(from: Trigger(.control, 0x53)))
        #expect(ActionsRingSpec.canOpen(from: Trigger(.hidBit, 5)))
        #expect(ActionsRingSpec.canOpen(from: Trigger(.key, 105)))
        // A wheel or tilt notch, the thumb wheel's steps and a trackpad gesture are over in an instant: nothing to hold.
        #expect(!ActionsRingSpec.canOpen(from: Trigger(.wheel, WheelDirection.up.rawValue)))
        #expect(!ActionsRingSpec.canOpen(from: Trigger(.wheel, WheelDirection.tiltLeft.rawValue)))
        #expect(!ActionsRingSpec.canOpen(from: Trigger(.control, LogitechControls.thumbLeft)))
        #expect(!ActionsRingSpec.canOpen(from: Trigger(.control, LogitechControls.thumbRight)))
        #expect(!ActionsRingSpec.canOpen(from: Trigger(.gesture, 0)))
    }
}
