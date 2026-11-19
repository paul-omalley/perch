import Foundation
import CoreGraphics
import RemapperCore

/// One physical control on the mouse: where its pin sits and what to call it.
struct ControlSpec: Identifiable, Hashable {
    let trigger: Trigger
    let name: String
    /// Text on the pin ("1"), or nil to use `symbol`.
    let label: String?
    let symbol: String?
    /// Mouse Assistant's own pin position: a percentage offset from the centre of its
    /// device image (its `button_location` values), so pins land exactly where they do there.
    let artOffset: CGPoint
    /// Position in the fallback drawing, as a fraction of its box.
    let drawnPosition: CGPoint
    /// Where to put the pin when the control is too crowded to mark in place, in the same units
    /// as `artOffset`. A thin line then joins the pin to the real spot.
    var calloutOffset: CGPoint?
    /// False for a control that exists but has no known place in the picture yet. It is
    /// listed and editable, just not marked.
    var showsPin = true

    var id: Trigger { trigger }
    var isWheel: Bool { trigger.kind == .wheel }

    /// Left and right click: replacing them is an easy way to lose the use of the mouse.
    var isCritical: Bool { trigger.kind == .hidBit && trigger.value <= 1 }

    /// The control's real spot as a fraction of the device image.
    var artFraction: CGPoint { CGPoint(x: 0.5 + artOffset.x / 100, y: 0.5 + artOffset.y / 100) }

    /// Where its pin sits as a fraction of the device image (the real spot unless called out).
    var pinFraction: CGPoint {
        guard let c = calloutOffset else { return artFraction }
        return CGPoint(x: 0.5 + c.x / 100, y: 0.5 + c.y / 100)
    }

    var isCalledOut: Bool { calloutOffset != nil }

    /// The same control with its pin moved to `(x, y)`, joined to the real spot by a line.
    fileprivate func calledOut(x: Double, y: Double) -> ControlSpec {
        var c = self
        c.calloutOffset = CGPoint(x: x, y: y)
        return c
    }

    fileprivate static func button(_ bit: Int, _ name: String, art: (Double, Double), drawn: (Double, Double)) -> ControlSpec {
        ControlSpec(trigger: Trigger(.hidBit, bit), name: name, label: "\(bit + 1)", symbol: nil,
                    artOffset: CGPoint(x: art.0, y: art.1), drawnPosition: CGPoint(x: drawn.0, y: drawn.1))
    }

    /// A Logitech control, placed by its position in the picture as percentages from the
    /// top-left corner (what Logitech's own app data gives).
    fileprivate static func logi(_ cid: Int, _ name: String, _ label: String, x: Double, y: Double,
                                 pin: (x: Double, y: Double)? = nil) -> ControlSpec {
        var c = ControlSpec(trigger: Trigger(.control, cid), name: name, label: label, symbol: nil,
                            artOffset: CGPoint(x: x - 50, y: y - 50), drawnPosition: CGPoint(x: x / 100, y: y / 100))
        if let pin { c.calloutOffset = CGPoint(x: pin.x - 50, y: pin.y - 50) }
        return c
    }

    /// A control with no marked place in the picture.
    fileprivate static func unplaced(_ cid: Int, _ name: String) -> ControlSpec {
        var c = ControlSpec(trigger: Trigger(.control, cid), name: name, label: nil, symbol: "questionmark",
                            artOffset: .zero, drawnPosition: .zero)
        c.showsPin = false
        return c
    }

    fileprivate static func wheel(_ d: WheelDirection, _ symbol: String, art: (Double, Double), drawn: (Double, Double)) -> ControlSpec {
        ControlSpec(trigger: Trigger(.wheel, d.rawValue), name: d.title, label: nil, symbol: symbol,
                    artOffset: CGPoint(x: art.0, y: art.1), drawnPosition: CGPoint(x: drawn.0, y: drawn.1))
    }
}

/// A device the diagram can show.
struct DeviceLayout {
    let name: String
    /// Image name in the app bundle's Resources (without extension).
    let imageName: String
    /// The part of the image worth showing, as fractions of it. The vendor images carry a
    /// lot of empty margin; cropping keeps the pins from crowding.
    let crop: CGRect
    let controls: [ControlSpec]
    /// Pin diameters. The HUGE's controls sit close together in the vendor image.
    var buttonPin: CGFloat = 28
    var wheelPin: CGFloat = 22

    var isLogitech: Bool { controls.first?.trigger.kind == .control }

    /// A photo on disk (for a mouse Perch registered), as a full path. Built-in mice use `imageName`.
    var photoPath: String?
    /// For a mouse with a photo of its own: the registered device whose pins the person can arrange.
    var arrangeableKind: DeviceKind?
    /// True once the person has put the pins where they belong on the photo.
    var pinsPlaced = false

    /// The drawing to use when there is no product picture.
    enum Illustration { case trackball, symmetricMouse }
    var illustration: Illustration = .trackball

    /// The layout to draw for a device scope (the IST Pro when none is chosen).
    static func layout(for device: DeviceKind?) -> DeviceLayout {
        guard let device else { return .istPro }
        if device.isTrackpad { return .trackpad }
        if !device.isBuiltIn { return .generic(for: device) }
        switch device {
        case .huge: return .huge
        case .mxMaster3S: return .mxMaster3S
        case .mxMaster4: return .mxMaster4
        case .spotlight1: return .spotlight1
        case .spotlight2: return .spotlight2
        case .proX2Superstrike: return .proX2Superstrike
        default: return .istPro
        }
    }

    /// ELECOM IST Pro (M-IPT10MR): 8 buttons plus a wheel and tilt. Pin positions are
    /// Mouse Assistant's own.
    static let istPro = DeviceLayout(
        name: "ELECOM IST Pro",
        imageName: "IST-Pro",
        crop: CGRect(x: 0.26, y: 0.12, width: 0.48, height: 0.78),
        controls: [
            .button(0, "Main button", art: (-4.0, -27.5), drawn: (0.407, 0.175)),
            .button(1, "Sub button", art: (7.2, -30.4), drawn: (0.661, 0.138)),
            .button(2, "Middle button (wheel click)", art: (4.0, -22.0), drawn: (0.589, 0.247)),
            .button(3, "Back", art: (-7.1, -17.6), drawn: (0.339, 0.303)),
            .button(4, "Forward", art: (-9.1, -25.5), drawn: (0.293, 0.201)),
            .button(5, "Button 6", art: (-5.2, 4.7), drawn: (0.381, 0.596)),
            .button(6, "Button 7", art: (-6.3, -2.7), drawn: (0.356, 0.499)),
            .button(7, "Button 8", art: (14.5, -19.5), drawn: (0.826, 0.281)),
            .wheel(.up, "chevron.up", art: (2.2, -28.0), drawn: (0.589, 0.190)),
            .wheel(.down, "chevron.down", art: (4.5, -15.3), drawn: (0.602, 0.338)),
            .wheel(.tiltLeft, "chevron.left", art: (0.0, -21.1), drawn: (0.488, 0.262)),
            .wheel(.tiltRight, "chevron.right", art: (7.5, -22.7), drawn: (0.690, 0.236)),
        ])
}

extension DeviceLayout {
    /// ELECOM HUGE (M-HT1DR / M-HT1UR): the same eight buttons and wheel/tilt, with Fn1 to
    /// Fn3 as buttons 6 to 8. Pin positions are Mouse Assistant's own for this model. The
    /// image shows the mouse from the top and from the side, so some pins crowd together.
    static let huge = DeviceLayout(
        name: "ELECOM HUGE",
        imageName: "HUGE",
        crop: CGRect(x: 0.08, y: 0.12, width: 0.78, height: 0.70),
        controls: [
            // The side view packs eight controls into a few pixels, so their pins are called
            // out into a column in the gap between the two views, in the order of their spots
            // from top to bottom so the lines do not cross.
            .button(0, "Main button", art: (22.8, 2.9), drawn: (0.407, 0.175)).calledOut(x: 6, y: 16),
            .button(1, "Sub button", art: (-15.7, -23.6), drawn: (0.661, 0.138)),
            .button(2, "Middle button (wheel click)", art: (24.9, -4.7), drawn: (0.589, 0.247)).calledOut(x: 6, y: -8),
            .button(3, "Back", art: (28.8, -2.4), drawn: (0.339, 0.303)).calledOut(x: 6, y: 4),
            .button(4, "Forward", art: (27.1, -12.0), drawn: (0.293, 0.201)).calledOut(x: 6, y: -26),
            .button(5, "Fn1 (button 6)", art: (-36.3, -17.1), drawn: (0.381, 0.596)),
            .button(6, "Fn2 (button 7)", art: (-33.1, -12.2), drawn: (0.356, 0.499)),
            .button(7, "Fn3 (button 8)", art: (-11.5, -20.7), drawn: (0.826, 0.281)),
            .wheel(.up, "chevron.up", art: (24.0, -9.3), drawn: (0.589, 0.190)).calledOut(x: 6, y: -20),
            .wheel(.down, "chevron.down", art: (26.0, -0.4), drawn: (0.602, 0.338)).calledOut(x: 6, y: 10),
            .wheel(.tiltLeft, "chevron.left", art: (22.3, -3.5), drawn: (0.488, 0.262)).calledOut(x: 6, y: -2),
            .wheel(.tiltRight, "chevron.right", art: (27.4, -6.2), drawn: (0.690, 0.236)).calledOut(x: 6, y: -14),
        ],
        buttonPin: 22, wheelPin: 20)
}

extension DeviceLayout {
    /// Logitech MX Master 3S. Only the controls that can be remapped have pins: the left and
    /// right buttons cannot be taken over. Pin positions are from Logitech Options+.
    static let mxMaster3S = DeviceLayout(
        name: "Logitech MX Master 3S",
        imageName: "MX-Master-3S",
        crop: CGRect(x: 0, y: 0, width: 1, height: 1),
        controls: [
            .logi(LogitechControls.middleClick, "Middle button (wheel click)", "1", x: 71, y: 15),
            .logi(LogitechControls.smartShiftButton, "Top button (SmartShift)", "2", x: 81, y: 34),
            .logi(LogitechControls.forward, "Forward", "3", x: 35, y: 43),
            .logi(LogitechControls.back, "Back", "4", x: 41, y: 53.5),
            .logi(LogitechControls.gestureButton, "Gesture button (thumb)", "5", x: 8, y: 58),
            .logi(LogitechControls.thumbLeft, "Thumb wheel: left", "6", x: 55, y: 50, pin: (x: 24, y: 47)),
            .logi(LogitechControls.thumbRight, "Thumb wheel: right", "7", x: 55, y: 53, pin: (x: 24, y: 54)),
        ])

    /// Logitech MX Master 4 (Developer Edition picture). The haptic panel is a plain button until something is bound
    /// to it. Left and right click and the virtual gesture control (0xD7) have no pin. Pins are LogitechPins.mxMaster4.
    static let mxMaster4 = DeviceLayout(
        name: "Logitech MX Master 4",
        imageName: "MX-Master-4",
        crop: CGRect(x: 0, y: 0, width: 1, height: 1),
        controls: LogitechPins.mxMaster4.map { p in
            .logi(p.cid, p.name, p.label, x: p.x, y: p.y, pin: p.calloutX.flatMap { cx in p.calloutY.map { (x: cx, y: $0) } })
        })

    /// The original Logitech Spotlight (2018). Its next and back buttons are the long-press
    /// events: a short press still sends its ordinary key. Positions are from Logitech Options+.
    static let spotlight1 = DeviceLayout(
        name: "Logitech Spotlight",
        imageName: "Spotlight-1",
        crop: CGRect(x: 0, y: 0, width: 1, height: 0.62),
        controls: [
            .logi(LogitechControls.pointerButton, "Pointer button", "1", x: 50, y: 13.5),
            .logi(LogitechControls.holdNext, "Next button (long press)", "2", x: 50, y: 28.2),
            .logi(LogitechControls.holdBack, "Back button (long press)", "3", x: 50, y: 43.1),
        ])

    /// Logitech Spotlight 2: a large force-sensing highlight button, Back and Next side by side,
    /// and an Action button on the right edge. Each of Back, Next and Action has a short press and
    /// a long press as separate controls. The IDs were matched by pressing each button (the
    /// hardest press of the highlight button has not been seen yet). The artwork is Logitech's
    /// product photo.
    static let spotlight2 = DeviceLayout(
        name: "Logitech Spotlight 2",
        imageName: "Spotlight-2",
        crop: CGRect(x: 0, y: 0, width: 1, height: 0.68),
        controls: [
            .logi(LogitechControls.highlightLight, "Highlight button (light press)", "1", x: 47, y: 15, pin: (x: 12, y: 7)),
            .logi(LogitechControls.pointerButton, "Highlight button (firm press)", "2", x: 50, y: 19, pin: (x: 12, y: 14)),
            .logi(LogitechControls.highlightHard, "Highlight button (hardest press)", "3", x: 53, y: 23, pin: (x: 12, y: 21)),
            .logi(LogitechControls.presenterBack, "Back", "4", x: 40, y: 32, pin: (x: 12, y: 30)),
            .logi(LogitechControls.holdBack, "Back (long press)", "5", x: 44, y: 35, pin: (x: 12, y: 37)),
            .logi(LogitechControls.actionButton, "Action button", "6", x: 64.8, y: 15.8, pin: (x: 88, y: 10)),
            .logi(LogitechControls.actionButtonLong, "Action button (long press)", "7", x: 64.8, y: 18.2, pin: (x: 88, y: 17)),
            .logi(LogitechControls.next, "Next", "8", x: 56, y: 32, pin: (x: 88, y: 30)),
            .logi(LogitechControls.holdNext, "Next (long press)", "9", x: 59, y: 35, pin: (x: 88, y: 37)),
            .unplaced(0x1B0, "Extra control 0x1B0"),
        ])
}

extension DeviceKind {
    /// The SF Symbol for this kind of device in menus.
    var symbol: String { self == .spotlight1 || self == .spotlight2 ? "av.remote" : "computermouse" }
}

extension DeviceLayout {
    /// Logitech G PRO X2 SUPERSTRIKE: left and right buttons, wheel click, and two side buttons.
    /// They arrive as ordinary mouse buttons 1 to 5, so they use the same triggers as the ELECOM
    /// mice. The picture is Logitech's own product shot (top view); the side buttons are on the
    /// left flank, out of sight from above, so their pins are called out to the side.
    /// If the picture is missing a drawing stands in.
    static let proX2Superstrike = DeviceLayout(
        name: "Logitech G PRO X2 SUPERSTRIKE",
        imageName: "G-PRO-X2-Superstrike",
        crop: CGRect(x: 0, y: 0, width: 1, height: 1),
        controls: [
            .button(0, "Left button", art: (-20, -30), drawn: (0.28, 0.17)),
            .button(1, "Right button", art: (20, -30), drawn: (0.72, 0.17)),
            .button(2, "Middle button (wheel click)", art: (0, -35), drawn: (0.50, 0.21)),
            .button(3, "Back (side)", art: (-45, -4), drawn: (0.085, 0.47)).calledOut(x: -60, y: 2),
            .button(4, "Forward (side)", art: (-45, -14), drawn: (0.085, 0.34)).calledOut(x: -60, y: -14),
        ],
        illustration: .symmetricMouse)
}

extension DeviceLayout {
    /// A mouse Perch only knows from USB: its buttons in the order the mouse numbers them, drawn on a
    /// generic mouse until there is a better picture. Buttons 1 to 3 sit on top, then the side buttons
    /// run up the left flank and, past four of those, down the right.
    static func generic(for kind: DeviceKind) -> DeviceLayout {
        let traits = kind.traits
        let count = max(2, min(traits?.buttonCount ?? 5, 16))
        var controls: [ControlSpec] = []
        for n in 1...count {
            let name = traits?.buttonName(n) ?? "Button \(n)"
            let drawn: (Double, Double)
            switch n {
            case 1: drawn = (0.28, 0.17)
            case 2: drawn = (0.72, 0.17)
            case 3: drawn = (0.50, 0.21)
            case 4...7: drawn = (0.085, 0.47 - 0.11 * Double(n - 4))
            default: drawn = (0.915, 0.47 - 0.11 * Double((n - 8) % 4))
            }
            controls.append(.button(n - 1, name, art: (0, 0), drawn: drawn))
        }
        if traits?.hasScrollWheel ?? true {
            controls.append(.wheel(.up, "chevron.up", art: (0, 0), drawn: (0.50, 0.09)))
            controls.append(.wheel(.down, "chevron.down", art: (0, 0), drawn: (0.50, 0.33)))
        }
        if let t = traits, t.vendorID == ElecomCatalog.vendorID, let known = ElecomCatalog.entry(productID: t.productID),
           let image = known.imageName, VendorArt.image(named: image) != nil {
            return elecomCatalogLayout(kind: kind, traits: t, known: known, imageName: image)
        }
        let photoPath = traits?.photo.map { DeviceRegistryStore.artURL(for: $0).path }
        // With a photo, the pins go on the photo, where the person has put them (or in a row to be dragged).
        if let photoPath, FileManager.default.fileExists(atPath: photoPath), let traits {
            let buttonsAndWheel = controls
            let placed = traits.pins != nil
            var onPhoto: [ControlSpec] = []
            var row = 0
            for c in buttonsAndWheel {
                var spec = c
                let key = DeviceTraits.pinKey(kind: "\(c.trigger.kind)", value: c.trigger.value)
                let fraction: CGPoint
                if let saved = traits.pins?[key], saved.count == 2 {
                    fraction = CGPoint(x: saved[0], y: saved[1])
                } else {
                    // A tidy row along the top, buttons first then the wheel.
                    let count = max(1, buttonsAndWheel.count - 1)
                    fraction = CGPoint(x: 0.08 + 0.84 * Double(row) / Double(count), y: c.isWheel ? 0.14 : 0.06)
                }
                row += 1
                spec = ControlSpec(trigger: c.trigger, name: c.name, label: c.label, symbol: c.symbol,
                                   artOffset: CGPoint(x: (fraction.x - 0.5) * 100, y: (fraction.y - 0.5) * 100),
                                   drawnPosition: c.drawnPosition)
                onPhoto.append(spec)
            }
            var layout = DeviceLayout(name: kind.title, imageName: photoPath, crop: CGRect(x: 0, y: 0, width: 1, height: 1),
                                      controls: onPhoto)
            layout.photoPath = photoPath
            layout.arrangeableKind = kind
            layout.pinsPlaced = placed
            return layout
        }
        var layout = DeviceLayout(name: kind.title, imageName: "", crop: CGRect(x: 0, y: 0, width: 1, height: 1),
                                  controls: controls, illustration: .symmetricMouse)
        layout.photoPath = photoPath
        return layout
    }
}

extension DeviceLayout {
    /// A mouse from ELECOM's catalogue: its own picture, with pins where Mouse Assistant puts them.
    fileprivate static func elecomCatalogLayout(kind: DeviceKind, traits: DeviceTraits, known: ElecomCatalogEntry, imageName: String) -> DeviceLayout {
        var controls: [ControlSpec] = []
        for pin in known.pins {
            let art = (pin.x, pin.y)
            let drawn = (0.5 + pin.x / 100, 0.5 + pin.y / 100)
            if pin.name.hasPrefix("Button"), let n = Int(pin.name.dropFirst(6)), n >= 1, n <= traits.buttonCount {
                controls.append(.button(n - 1, traits.buttonName(n), art: art, drawn: drawn))
            } else if let direction = [("WheelUp", WheelDirection.up, "chevron.up"), ("WheelDown", .down, "chevron.down"),
                                        ("TiltLeft", .tiltLeft, "chevron.left"), ("TiltRight", .tiltRight, "chevron.right")]
                .first(where: { $0.0 == pin.name }) {
                controls.append(.wheel(direction.1, direction.2, art: art, drawn: drawn))
            }
        }
        let c = known.crop ?? [0, 0, 1, 1]
        var layout = DeviceLayout(name: kind.title, imageName: imageName,
                                  crop: CGRect(x: c[0], y: c[1], width: c[2], height: c[3]), controls: controls)
        layout.buttonPin = 22; layout.wheelPin = 20
        return layout
    }
}
