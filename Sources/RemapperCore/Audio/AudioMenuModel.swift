import Foundation

// What the audio section of the menu shows, worked out from the connected devices and the settings. Pure: the menu only draws it.

public struct AudioMenuRow: Sendable, Equatable {
    public var uid: String
    public var title: String
    public var isDefault: Bool
    /// True when the rule lists this device (R-A1), whatever the hardware currently says.
    public var isMuted: Bool
    public var muteControl: MuteControl

    public init(uid: String, title: String, isDefault: Bool, isMuted: Bool, muteControl: MuteControl) {
        self.uid = uid; self.title = title; self.isDefault = isDefault; self.isMuted = isMuted; self.muteControl = muteControl
    }
}

public struct AudioMenuModel: Sendable, Equatable {
    public var outputs: [AudioMenuRow]
    public var inputs: [AudioMenuRow]
    /// The name of the default output when it is hidden, so the menu can say so on a status line.
    public var hiddenDefaultOutput: String?
    /// The name of the default input when it is hidden.
    public var hiddenDefaultInput: String?

    public init(outputs: [AudioMenuRow] = [], inputs: [AudioMenuRow] = [], hiddenDefaultOutput: String? = nil, hiddenDefaultInput: String? = nil) {
        self.outputs = outputs; self.inputs = inputs
        self.hiddenDefaultOutput = hiddenDefaultOutput; self.hiddenDefaultInput = hiddenDefaultInput
    }

    public static func make(devices: [AudioDevice], defaultOutput: String?, defaultInput: String?, settings: AudioSettings) -> AudioMenuModel {
        guard settings.enabled else { return AudioMenuModel() }
        let s = settings.clamped
        let hidden = Set(s.hiddenDevices)

        func rows(_ scope: AudioScope, defaultUID: String?, muted: [String]) -> (rows: [AudioMenuRow], hiddenDefault: String?) {
            let mutedSet = Set(muted)
            var rows: [AudioMenuRow] = []
            var hiddenDefault: String?
            for d in devices where d.has(scope) {
                if hidden.contains(d.uid) {
                    if d.uid == defaultUID { hiddenDefault = d.name }
                    continue
                }
                rows.append(AudioMenuRow(uid: d.uid, title: d.name, isDefault: d.uid == defaultUID,
                                         isMuted: mutedSet.contains(d.uid), muteControl: d.muteControl(for: scope)))
            }
            return (rows, hiddenDefault)
        }

        let out = rows(.output, defaultUID: defaultOutput, muted: s.mutedOutputs)
        let inp = rows(.input, defaultUID: defaultInput, muted: s.mutedInputs)
        return AudioMenuModel(outputs: out.rows, inputs: inp.rows, hiddenDefaultOutput: out.hiddenDefault, hiddenDefaultInput: inp.hiddenDefault)
    }
}
