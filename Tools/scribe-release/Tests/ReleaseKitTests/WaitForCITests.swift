import Foundation
import Testing

/// Scripts/wait-for-ci.sh, which lets a release go out, with a `gh` that gives
/// one prepared answer per call.
@Suite struct WaitForCITests {
    static let commit = "d4b18f459f90e0308a6013aecb4e313cddceb755"

    @Test func passesWhenEveryJobPassed() throws {
        let result = try waitForCI(answers: [runs(run(51, "completed", "success")), jobs("success", "success")])
        #expect(result.status == 0)
        #expect(result.output.contains("CI passed on \(Self.commit)"))
        // A pull request's run tested another commit.
        #expect(result.asked == [
            "repos/iTvX/scribe/actions/workflows/ci.yml/runs?event=push&branch=main&head_sha=\(Self.commit)&per_page=100",
            "repos/iTvX/scribe/actions/runs/51/attempts/1/jobs?per_page=100",
        ])
    }

    /// The tag arrives right after the merge, and GitHub fails now and then.
    @Test func waitsUntilCIIsThereAndDone() throws {
        let result = try waitForCI(answers: [
            runs(), nil, "<html>", runs(run(51, "queued")), nil, runs(run(51, "in_progress")),
            runs(run(51, "completed", "success")), nil,
            runs(run(51, "completed", "success")), jobs("success", nil),
            runs(run(51, "completed", "success")), jobs("success", "success"),
        ])
        #expect(result.status == 0)
        #expect(result.asked.count == 12)
        #expect(result.output.contains("CI has no run"))
        #expect(result.output.contains("CI is queued"))
        #expect(result.output.contains("CI is in_progress"))
    }

    @Test(arguments: ["failure", "cancelled", "timed_out", "skipped"])
    func failsWhenCIDidNotPass(conclusion: String) throws {
        let result = try waitForCI(answers: [runs(run(51, "completed", conclusion))])
        #expect(result.status == 1)
        #expect(result.asked.count == 1)
        #expect(result.output.contains("::error::CI did not pass on \(Self.commit) (\(conclusion))"))
        #expect(result.output.contains("gh run rerun 51)"))
        #expect(result.output.contains("gh run rerun 7 --failed)"))
    }

    /// As when only documentation changed: CI succeeds with its tests skipped.
    @Test func skippedTestsDoNotCount() throws {
        let result = try waitForCI(answers: [runs(run(51, "completed", "success")), jobs("success", "skipped")])
        #expect(result.status == 1)
        #expect(result.output.contains("::error::CI did not test \(Self.commit)"))
        #expect(result.output.contains("skipped: Job 2."))
    }

    @Test func theNewestRunCounts() throws {
        let passed = run(51, "completed", "success")
        let failed = run(52, "completed", "failure")
        for answer in [runs(passed, failed), runs(failed, passed)] {
            let result = try waitForCI(answers: [answer, jobs("success")])
            #expect(result.status == 1)
            #expect(result.output.contains("gh run rerun 52)"))
        }
        #expect(try waitForCI(answers: [runs(failed, run(53, "completed", "success")), jobs("success")]).status == 0)
    }

    @Test func aRerunCountsByItsNewAttempt() throws {
        let result = try waitForCI(answers: [
            runs(run(51, "in_progress", attempt: 2)), runs(run(51, "completed", "success", attempt: 2)), jobs("success"),
        ])
        #expect(result.status == 0)
        #expect(result.asked.last == "repos/iTvX/scribe/actions/runs/51/attempts/2/jobs?per_page=100")
    }

    @Test func givesUpWhenCIDoesNotStart() throws {
        for answers in [[runs()], [nil]] {
            let result = try waitForCI(answers: answers, patience: 0)
            #expect(result.status == 1)
            #expect(result.asked.count == 1)
            #expect(result.output.contains("::error::"))
            #expect(result.output.contains("gh run rerun 7 --failed)"))
        }
        // Once there, the run may take longer.
        let queued = runs(run(51, "queued"))
        let passed = [runs(run(51, "completed", "success")), jobs("success")]
        #expect(try waitForCI(answers: [queued] + passed, patience: 0).status == 0)
    }

    /// Nor may a run count as passed when its jobs are not known.
    @Test func givesUpWhenCIDoesNotEnd() throws {
        let passed = runs(run(51, "completed", "success"))
        for answers in [[runs(run(51, "queued"))], [passed, nil], [passed, jobs()], [passed, jobs("success", nil)]] {
            let result = try waitForCI(answers: answers, timeout: 0)
            #expect(result.status == 1)
            #expect(result.asked.count == answers.count)
            #expect(result.output.contains("::error::"))
            #expect(result.output.contains("gh run rerun 7 --failed)"))
        }
    }

    @Test func needsAFullCommit() throws {
        #expect(try waitForCI(commit: "d4b18f4", answers: []).status == 2)
        #expect(try waitForCI(commit: "v0.3.0", answers: []).status == 2)
    }

    // MARK: - GitHub's answers

    private func run(_ id: Int, _ status: String, _ conclusion: String? = nil, attempt: Int = 1) -> [String: Any] {
        [
            "id": id, "run_number": id, "run_attempt": attempt, "status": status, "conclusion": conclusion ?? NSNull(),
            "html_url": "https://github.com/iTvX/scribe/actions/runs/\(id)",
        ]
    }

    private func runs(_ runs: [String: Any]...) -> String {
        json(["total_count": runs.count, "workflow_runs": runs])
    }

    private func jobs(_ conclusions: String?...) -> String {
        json(["total_count": conclusions.count, "jobs": conclusions.enumerated().map { index, conclusion -> [String: Any] in
            ["name": "Job \(index + 1)", "conclusion": conclusion ?? NSNull()]
        }])
    }

    private func json(_ object: [String: Any]) -> String {
        (try? JSONSerialization.data(withJSONObject: object))?.text ?? ""
    }

    // MARK: - Running the script

    /// Answers the n-th call from the file named n; without one, GitHub is down.
    private static let gh = """
        #!/bin/bash
        cd "${0%/*}" || exit
        echo "$2" >> asked
        cat "$(($(wc -l < asked)))" 2> /dev/null || { echo "gh: HTTP 502" >&2; exit 1; }
        """

    private func waitForCI(
        commit: String = commit, answers: [String?], patience: Int = 60, timeout: Int = 60
    ) throws -> (status: Int32, output: String, asked: [String]) {
        let files = FileManager.default
        let directory = files.temporaryDirectory.appending(path: "scribe-wait-for-ci-\(UUID().uuidString)")
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: directory) }
        let gh = directory.appending(path: "gh")
        try Data(Self.gh.utf8).write(to: gh)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: gh.path)
        for (index, answer) in answers.enumerated() {
            try answer.map { try Data($0.utf8).write(to: directory.appending(path: "\(index + 1)")) }
        }

        let process = Process()
        // The repository, five levels above this file.
        process.executableURL = (0..<5).reduce(URL(filePath: #filePath)) { url, _ in url.deletingLastPathComponent() }
            .appending(path: "Scripts/wait-for-ci.sh")
        process.arguments = [commit]
        process.environment = [
            "PATH": "\(directory.path):\(ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin")",
            "GITHUB_REPOSITORY": "iTvX/scribe", "GITHUB_RUN_ID": "7",
            "CI_POLL": "0", "CI_PATIENCE": "\(patience)", "CI_TIMEOUT": "\(timeout)",
        ]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        try process.run()
        let text = try output.fileHandleForReading.readToEnd()?.text ?? ""
        process.waitUntilExit()

        let asked = (try? String(contentsOf: directory.appending(path: "asked"), encoding: .utf8)) ?? ""
        return (process.terminationStatus, text, asked.split(separator: "\n").map(String.init))
    }
}
