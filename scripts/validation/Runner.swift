import Foundation

// Integration test driver, never compiled into the app. Synthetic fixtures
// only. A deliberate process kill is isolated to this subprocess.
@main
struct Runner {
    static func main() async {
        do { try await run() } catch {
            print("RUN ERROR", error.localizedDescription, "code", TransferFailure.posix(error)?.rawValue ?? 0)
            exit(1)
        }
    }

    static func run() async throws {
        let args = CommandLine.arguments
        guard args.count >= 5 else { throw CopyIssue("expected mode, source, destination and journal directory") }
        let mode = args[1]
        let src = URL(filePath: args[2])
        let dst = URL(filePath: args[3], directoryHint: .isDirectory)
        let storage = URL(filePath: args[4], directoryHint: .isDirectory)
        guard storage.path.hasPrefix("/private/tmp/"), !storage.path.contains("..") else {
            throw CopyIssue("use a private temporary directory for validation")
        }
        if mode == "info" {
            for url in [src, dst] {
                let e = try Endpoint.read(url)
                let v = try url.resourceValues(forKeys: [.volumeSupportsExclusiveRenamingKey])
                print(
                    "volume", url.lastPathComponent, "uuid?", e.volume != nil, "share?", e.share != nil,
                    "network", e.network, "exclusiveRename", v.volumeSupportsExclusiveRenaming as Any, "id", e.root)
            }
            return
        }
        if mode == "review" {
            let finished = FinishedTransfer.history(in: storage)
            guard finished.count == 1, let record = finished.first,
                record.job.destination.path == dst.path
            else { throw CopyIssue("expected one completed review fixture") }
            let result = try await TargetReview.run(record.job, storage: storage)
            print("passed \(result.passed) failed \(result.failed) read \(result.read)")
            if result.failed != 0 { exit(2) }
            return
        }
        let threshold = Int64(args.dropFirst(5).first ?? "") ?? 0
        let pending = Transfer.pending(in: storage)
        let job: Transfer
        if mode == "resume" || mode == "confirm" || mode == "relocate-source" {
            guard pending.count == 1 else { throw CopyIssue("exactly one pending task required") }
            if mode == "confirm" {
                job = try await pending[0].confirmedTarget(dst)
                try await job.saveRelocation(in: storage)
            } else if mode == "relocate-source" {
                guard let parent = pending[0].sourceParents.first else { throw CopyIssue("missing parent") }
                job = try await pending[0].confirmedSources(from: parent, in: src.deletingLastPathComponent())
                try await job.saveRelocation(in: storage)
            } else {
                job = pending[0]
            }
            guard job.sources.map(\.path) == [src.path], job.destination.path == dst.path else {
                throw CopyIssue("recovery fixture mismatch")
            }
        } else {
            guard pending.isEmpty else { throw CopyIssue("use mode resume") }
            job = Transfer(
                id: UUID(), sources: [src], destination: dst, collision: .skip,
                strict: mode == "strict", direct: mode.hasPrefix("direct"), stayAwake: false)
        }
        let started = Date.now
        let result = try await CopyWorker.run(
            job, storage: storage, interval: 0,
            report: { progress in
                if threshold > 0, progress.written >= threshold && mode.hasSuffix("crash") {
                    kill(getpid(), SIGKILL)
                }
            })
        let seconds = Date.now.timeIntervalSince(started)
        print(
            "complete \(result.complete) failures \(result.failures) skipped \(result.skipped) written \(result.written) reused \(result.reused) verified \(result.verified) seconds \(seconds)"
        )
        for problem in result.messages.prefix(3) { print(problem) }
        if result.failures != 0 || result.skipped != 0 { exit(2) }
    }
}
