import Foundation
import RemapperCore

/// Writes the teleprompter library on one serial background queue, never on the main thread (Perch's event tap shares the main run loop,
/// and a save encodes and writes the whole script, up to a megabyte of text, while Pace is running). Saves coalesce: the latest save of a
/// script wins over one still waiting, and a delete drops that script's waiting save (`PendingLibraryWrites`). Writes reach the disk in the
/// order they were made. Anything that reads the library calls `waitUntilWritten()` first, on its own background queue, so it never reads
/// an older copy than the one last saved.
final class ScriptLibraryWriter {
    let library: ScriptLibrary
    private let queue = DispatchQueue(label: "au.trackballremapper.teleprompter.library-writes", qos: .utility)
    private let lock = NSLock()
    private var pending = PendingLibraryWrites()

    init(library: ScriptLibrary) { self.library = library }

    /// Saves the script soon, off the calling thread. Safe from any thread.
    func save(_ s: StoredScript) { enqueue { $0.save(s) } }

    /// Deletes the script's file soon, after anything already waiting. Safe from any thread.
    func delete(id: String) { enqueue { $0.delete(id: id) } }

    /// Returns once every write made before the call is on disk. Call it from a background queue (a library read), or from the main
    /// thread only as Perch quits, when the last place must be written before the process ends.
    func waitUntilWritten() { queue.sync { drain() } }

    private func enqueue(_ change: (inout PendingLibraryWrites) -> Bool) {
        lock.lock()
        let askDrain = change(&pending)
        lock.unlock()
        if askDrain { queue.async { [self] in drain() } }
    }

    /// On `queue` only.
    private func drain() {
        lock.lock()
        let writes = pending.take()
        lock.unlock()
        for write in writes {
            switch write {
            case .save(let s):
                do { try library.save(s) } catch { Log.info("teleprompter: could not save a script (\(type(of: error)))") }
            case .delete(let id):
                library.delete(id: id)
            }
        }
    }
}
