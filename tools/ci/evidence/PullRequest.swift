import Foundation

/// A miss always leaves the release's normal builds and tests enabled.
struct PullRequest {
    let local: CheckedTree
    let repository: Int
    let run: Int
    let attempt: Int
    let get: (String) throws -> Data

    struct Repository: Decodable { let id: Int }
    struct Association: Decodable {
        struct Ref: Decodable {
            let ref, sha: String
            let repo: Repository
        }
        let number: Int
        let mergedAt: String?
        let mergeCommitSha: String
        let base, head: Ref
    }
    struct Commit: Decodable {
        struct Object: Decodable { let sha: String }
        let sha: String
        let tree: Object
        let parents: [Object]
    }
    struct Run: Decodable {
        let id, runAttempt, workflowId: Int
        let repository, headRepository: Repository
        let path, event, status, headSha, headBranch: String
        let conclusion: String?
    }
    struct Job: Decodable {
        struct Step: Decodable { let name, conclusion: String }
        let runId, runAttempt: Int
        let headSha, name, status, conclusion: String
        let steps: [Step]
    }
    struct Artifact: Decodable {
        struct Owner: Decodable {
            let id, repositoryId, headRepositoryId: Int
            let headSha: String
        }
        let name: String
        let expired: Bool
        let workflowRun: Owner
    }
    struct Runs: Decodable { let totalCount: Int; let workflowRuns: [Run] }
    struct Jobs: Decodable { let totalCount: Int; let jobs: [Job] }
    struct Artifacts: Decodable { let totalCount: Int; let artifacts: [Artifact] }

    private func read<T: Decodable>(_ path: String) throws -> T {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(T.self, from: get(path))
    }

    private func sameProject(_ candidate: Run) -> Bool {
        candidate.repository.id == repository && candidate.headRepository.id == repository &&
            candidate.path == CheckedTree.path && candidate.workflowId > 0
    }

    private func checkedRun(_ pull: Association) throws -> Run {
        let release: Run = try read("actions/runs/\(run)")
        guard sameProject(release), release.event == "workflow_dispatch", release.headBranch == "main",
              release.id == run, release.runAttempt == attempt, release.headSha == local.commit else {
            throw Mismatch.workflow
        }
        let candidates: Runs = try read("actions/workflows/build.yml/runs?event=pull_request&head_sha=\(pull.head.sha)&per_page=2")
        guard candidates.totalCount == 1, candidates.workflowRuns.count == 1,
              let candidate = candidates.workflowRuns.first, sameProject(candidate),
              candidate.workflowId == release.workflowId, candidate.event == "pull_request",
              candidate.headSha == pull.head.sha, candidate.headBranch == pull.head.ref,
              candidate.id > 0, candidate.runAttempt > 0, candidate.status == "completed",
              candidate.conclusion == "success" else { throw Mismatch.run }
        return candidate
    }

    private func passed(_ candidate: Run) throws {
        let list: Jobs = try read("actions/runs/\(candidate.id)/attempts/\(candidate.runAttempt)/jobs")
        let checks = list.jobs.filter { $0.name == "pr" }
        guard list.totalCount == list.jobs.count, checks.count == 1, let job = checks.first,
              job.runId == candidate.id, job.runAttempt == candidate.runAttempt,
              job.headSha == candidate.headSha, job.status == "completed", job.conclusion == "success" else {
            throw Mismatch.job
        }
        for name in ["Every target built, and the tests that draw nothing",
                     "The iPhone and Mac apps built, on Linux",
                     "Examples, project recovery and Mac editor controls",
                     "Keep the tested tree"] {
            guard job.steps.filter({ $0.name == name }).map(\.conclusion) == ["success"] else { throw Mismatch.job }
        }
    }

    private func checkout(_ candidate: Run) throws -> String {
        let list: Artifacts = try read("actions/runs/\(candidate.id)/artifacts?per_page=100")
        let label = try CheckedTree.label(run: candidate.id, attempt: candidate.runAttempt)
        let receipts = list.artifacts.filter { $0.name.hasPrefix(label) }
        guard list.totalCount == list.artifacts.count, receipts.count == 1, let receipt = receipts.first,
              !receipt.expired, receipt.workflowRun.id == candidate.id,
              receipt.workflowRun.repositoryId == repository, receipt.workflowRun.headRepositoryId == repository,
              receipt.workflowRun.headSha == candidate.headSha else { throw Mismatch.receipt }
        return try local.checkout(in: receipt.name, run: candidate.id, attempt: candidate.runAttempt)
    }

    func evidence() throws -> Int {
        let matches: [Association] = try read("commits/\(local.commit)/pulls?per_page=2")
        guard matches.count == 1, let pull = matches.first, pull.number > 0, pull.mergedAt != nil,
              pull.mergeCommitSha == local.commit, pull.base.ref == "main",
              pull.head.repo.id == repository, pull.base.repo.id == repository,
              CheckedTree.hash(pull.base.sha), CheckedTree.hash(pull.head.sha) else { throw Mismatch.association }
        let candidate = try checkedRun(pull)
        try passed(candidate)
        let sha = try checkout(candidate)
        let commit: Commit = try read("git/commits/\(sha)")
        guard commit.sha == sha, commit.tree.sha == local.tree,
              commit.parents.map(\.sha) == [pull.base.sha, pull.head.sha] else { throw Mismatch.merge }
        // A retry started while reading the job or artifact invalidates this decision.
        let last: Run = try read("actions/runs/\(candidate.id)")
        guard last.id == candidate.id, last.runAttempt == candidate.runAttempt,
              last.status == "completed", last.conclusion == "success" else { throw Mismatch.run }
        return candidate.id
    }
}
