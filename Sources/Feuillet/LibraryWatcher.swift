import Foundation
import CoreServices

/// Prévient quand des fichiers de la bibliothèque changent sur le disque (FSEvents) : une autre app,
/// le Finder ou iCloud. Les fichiers et dossiers cachés (`.feuillet`, `.feuillet.json`) sont ignorés :
/// ce sont les coulisses de Feuillet. Les événements rapprochés sont regroupés.
@MainActor
final class LibraryWatcher {
    private let root: String
    private let onChange: @MainActor (_ paths: Set<String>) -> Void
    private var pendingPaths: Set<String> = []
    private var pending: Task<Void, Never>?
    /// Le flux FSEvents ; manipulé seulement sur le fil principal, et à la destruction.
    private nonisolated(unsafe) var stream: FSEventStreamRef?

    /// - Parameter onChange: reçoit les chemins modifiés (absolus, sans lien symbolique résolu).
    init(root: URL, onChange: @escaping @MainActor (_ paths: Set<String>) -> Void) {
        self.root = root.standardizedFileURL.path
        self.onChange = onChange

        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        let callback: FSEventStreamCallback = { _, info, _, paths, _, _ in
            guard let info else { return }
            let watcher = Unmanaged<LibraryWatcher>.fromOpaque(info).takeUnretainedValue()
            let list = (unsafeBitCast(paths, to: NSArray.self) as? [String]) ?? []
            // Le flux est servi sur la file principale (voir FSEventStreamSetDispatchQueue).
            MainActor.assumeIsolated { watcher.receive(list) }
        }
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents)
        stream = FSEventStreamCreate(
            nil, callback, &context, [self.root] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.3, flags
        )
        if let stream {
            FSEventStreamSetDispatchQueue(stream, .main)
            FSEventStreamStart(stream)
        }
    }

    deinit {
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
    }

    private func receive(_ paths: [String]) {
        let visible = paths.filter { path in
            guard path.hasPrefix(root) else { return false }
            return !path.dropFirst(root.count).split(separator: "/").contains { $0.hasPrefix(".") }
        }
        guard !visible.isEmpty else { return }
        pendingPaths.formUnion(visible)
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled, let self else { return }
            let paths = self.pendingPaths
            self.pendingPaths = []
            self.onChange(paths)
        }
    }
}
