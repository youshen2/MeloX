import Foundation

nonisolated protocol LocalLibraryTrashing: Sendable {
    func trash(_ url: URL, fingerprint: LocalFileFingerprint) async throws -> URL
    func restore(_ trashURL: URL, to original: URL, fingerprint: LocalFileFingerprint) async throws
}

nonisolated struct LocalLibraryTrashResult: Sendable {
    var removed = 0
    var failures: [String] = []
}

nonisolated enum LocalLibraryTrashService {
    static func run(store: LocalLibraryStore, ids: [UUID], driver: any LocalLibraryTrashing) async -> LocalLibraryTrashResult {
        var result = LocalLibraryTrashResult()
        for id in ids {
            do {
                let before = await store.snapshot()
                guard let original = before.tracks.first(where: { $0.id == id }),
                      let folder = before.folders.first(where: { $0.id == original.folderID }),
                      folder.kind == .managed || !folder.isReadOnly else { throw LocalLibraryError.missingPermission }
                let access = try LocalLibraryFolderAccess.resolve(folder)
                defer { withExtendedLifetime(access) {} }
                let url = access.url.appending(path: original.relativePath).resolvingSymlinksInPath().standardizedFileURL
                guard LocalLibraryFiles.contains(url, in: access.url), url.path == original.fileURL.resolvingSymlinksInPath().standardizedFileURL.path else {
                    throw LocalLibraryError.outsideFolder
                }
                let track = try await store.beginTrash(id)
                do {
                    let trashURL = try await driver.trash(url, fingerprint: track.fingerprint)
                    do { try await store.finishTrash(id, trashURL: trashURL); result.removed += 1 }
                    catch let writeError {
                        // If the database cannot commit, restore the same bytes
                        // without replacing a newly created file at the source.
                        do {
                            try await driver.restore(trashURL, to: url, fingerprint: track.fingerprint)
                            try await store.cancelTrash(id)
                        } catch {
                            throw NSError(domain: "LocalLibraryTrash", code: 2, userInfo: [NSLocalizedDescriptionKey:
                                "\(track.title)：恢复待处理，文件位置 \(trashURL.path)；\(error.localizedDescription)"])
                        }
                        throw NSError(domain: "LocalLibraryTrash", code: 1, userInfo: [NSLocalizedDescriptionKey:
                            "\(track.title)：索引保存失败，文件已还原；\(writeError.localizedDescription)"])
                    }
                } catch {
                    // Keep the intent when a file already left its source and
                    // rollback failed; startup will retain a missing record.
                    if FileManager.default.fileExists(atPath: url.path) { try? await store.cancelTrash(id) }
                    throw error
                }
            } catch { result.failures.append(error.localizedDescription) }
            await store.endTrashOperation(id)
        }
        return result
    }

    static func recover(store: LocalLibraryStore) async {
        let state = await store.snapshot()
        for id in state.userContent.pendingTrash {
            guard let track = state.tracks.first(where: { $0.id == id }),
                  let folder = state.folders.first(where: { $0.id == track.folderID }),
                  let access = try? LocalLibraryFolderAccess.resolve(folder) else { continue }
            defer { withExtendedLifetime(access) {} }
            // A disconnected volume is not evidence that trashing succeeded.
            guard FileManager.default.isReadableFile(atPath: access.url.path) else { continue }
            let exists = FileManager.default.fileExists(atPath: access.url.appending(path: track.relativePath).path)
            try? await store.recoverInterruptedTrash(id, sourceExists: exists)
        }
    }
}

#if os(macOS)
nonisolated struct LocalLibrarySystemTrash: LocalLibraryTrashing {
    func trash(_ url: URL, fingerprint: LocalFileFingerprint) async throws -> URL {
        try await Task.detached(priority: .userInitiated) {
            var coordinationError: NSError?
            var outcome: Result<URL, Error>?
            NSFileCoordinator().coordinate(writingItemAt: url, options: .forDeleting, error: &coordinationError) { coordinated in
                outcome = Result {
                    guard try LocalLibraryFiles.fingerprint(coordinated) == fingerprint else { throw LocalLibraryError.fileChanged }
                    var destination: NSURL?
                    try FileManager.default.trashItem(at: coordinated, resultingItemURL: &destination)
                    guard let destination else { throw CocoaError(.fileWriteUnknown) }
                    return destination as URL
                }
            }
            if let coordinationError { throw coordinationError }
            guard let outcome else { throw CocoaError(.fileWriteUnknown) }
            return try outcome.get()
        }.value
    }
    func restore(_ trashURL: URL, to original: URL, fingerprint: LocalFileFingerprint) async throws {
        try await Task.detached(priority: .userInitiated) {
            guard !FileManager.default.fileExists(atPath: original.path),
                  try LocalLibraryFiles.fingerprint(trashURL) == fingerprint else { throw LocalLibraryError.fileChanged }
            try FileManager.default.moveItem(at: trashURL, to: original)
        }.value
    }
}
#endif
