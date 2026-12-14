import Darwin
import Foundation

/// A process-scoped advisory lock on the directory survives atomic manifest replacements.
struct RunLock {
    private let descriptor: Int32

    init(directory: URL) throws {
        descriptor = Darwin.open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { throw CatalogError.invalid("Cannot access the run folder.") }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            Darwin.close(descriptor)
            throw CatalogError.invalid("The run folder is busy or does not support locking.")
        }
    }

    func unlock() {
        Darwin.close(descriptor)
    }
}
