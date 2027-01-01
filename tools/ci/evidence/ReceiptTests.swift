import Foundation
import Testing

private struct Fixture {
    let build = String(repeating: "a", count: 40)
    let head = String(repeating: "b", count: 40)
    let base = String(repeating: "c", count: 40)
    let checkout = String(repeating: "d", count: 40)
    let tree = String(repeating: "e", count: 40)
    let workflow = String(repeating: "f", count: 40)
    let image = String(repeating: "4", count: 64)

    func inputs(_ id: String) throws -> CheckedTree {
        try CheckedTree(commit: id, tree: tree, workflow: workflow, image: image)
    }

    let jobs = "actions/runs/63/attempts/2/jobs"
    let artifacts = "actions/runs/63/artifacts?per_page=100"

    func verify(change: (inout [String: String]) -> Void = { _ in }) throws -> Int {
        let name = try inputs(checkout).name(run: 63, attempt: 2)
        let common = """
        "repository":{"id":91},"head_repository":{"id":91},"path":".github/workflows/build.yml","workflow_id":9
        """
        let pr = """
        {"id":63,"event":"pull_request","head_branch":"file","head_sha":"\(head)","run_attempt":2,
         "status":"completed","conclusion":"success",\(common)}
        """
        let run = """
        {"id":64,"event":"workflow_dispatch","head_branch":"main","head_sha":"\(build)","run_attempt":1,
         "status":"in_progress","conclusion":null,\(common)}
        """
        let steps = ["Every target built, and the tests that draw nothing",
                     "The iPhone and Mac apps built, on Linux",
                     "Examples, project recovery and Mac editor controls",
                     "Keep the tested tree"].map { #"{"name":"\#($0)","conclusion":"success"}"# }.joined(separator: ",")
        let receipt = """
        {"name":"\(name)","expired":false,"workflow_run":{"id":63,"head_sha":"\(head)","repository_id":91,"head_repository_id":91}}
        """
        var entries = [
            "commits/\(build)/pulls?per_page=2": """
            [{"number":1,"merged_at":"yesterday","merge_commit_sha":"\(build)",
              "head":{"repo":{"id":91},"ref":"file","sha":"\(head)"},
              "base":{"repo":{"id":91},"ref":"main","sha":"\(base)"}}]
            """,
            "actions/runs/64": run,
            "actions/workflows/build.yml/runs?event=pull_request&head_sha=\(head)&per_page=2":
                #"{"total_count":1,"workflow_runs":[\#(pr)]}"#,
            jobs: """
            {"total_count":1,"jobs":[{"name":"pr","head_sha":"\(head)","run_id":63,"run_attempt":2,
             "status":"completed","conclusion":"success","steps":[\(steps)]}]}
            """,
            artifacts: #"{"total_count":1,"artifacts":[\#(receipt)]}"#,
            "git/commits/\(checkout)": """
            {"sha":"\(checkout)","tree":{"sha":"\(tree)"},"parents":[{"sha":"\(base)"},{"sha":"\(head)"}]}
            """,
            "actions/runs/63": pr,
        ]
        change(&entries)
        return try PullRequest(local: inputs(build), repository: 91, run: 64, attempt: 1) { path in
            guard let value = entries[path] else { throw Mismatch.request }
            return Data(value.utf8)
        }.evidence()
    }
}

@Test func acceptsExactMergeAndImage() throws {
    let f = Fixture()
    #expect(try f.verify() == 63)
    let name = try f.inputs(f.checkout).name(run: 63, attempt: 2)
    #expect(name.utf8.count == 238)
    #expect(try f.inputs(f.build).checkout(in: name, run: 63, attempt: 2) == f.checkout)
    for bad in [name + "x", String(name.dropLast()), name.uppercased(), name + "\n",
                name.replacingOccurrences(of: f.checkout, with: String(repeating: "z", count: 40))] {
        #expect(throws: Mismatch.receipt) { try f.inputs(f.build).checkout(in: bad, run: 63, attempt: 2) }
    }
}

@Test func runBothChecksWhenIdentityOrSuccessIsUnclear() throws {
    let f = Fixture()
    let merge = "git/commits/\(f.checkout)"
    let query = "actions/workflows/build.yml/runs?event=pull_request&head_sha=\(f.head)&per_page=2"
    let changes: [(String, String, String, Mismatch)] = [
        (f.artifacts, f.tree, f.head, .receipt),
        (f.artifacts, f.workflow, f.head, .receipt),
        (f.artifacts, f.image, String(repeating: "5", count: 64), .receipt),
        (f.artifacts, "0002-", "0001-", .receipt),
        (f.artifacts, "false", "true", .receipt),
        (f.artifacts, #""id":63"#, #""id":62"#, .receipt),
        (f.artifacts, f.head, f.build, .receipt),
        (f.artifacts, "head_repository_id\":91", "head_repository_id\":92", .receipt),
        (f.artifacts, "checked-v1-", "execution-", .receipt),
        (f.artifacts, "total_count\":1", "total_count\":101", .receipt),
        (query, "success", "failure", .run),
        (query, "build.yml", "another.yml", .run),
        (query, "workflow_id\":9", "workflow_id\":1", .run),
        (query, "pull_request", "push", .run),
        (f.jobs, "run_attempt\":2", "run_attempt\":1", .job),
        (f.jobs, "Keep the tested tree", "Different step", .job),
        (f.jobs, "success", "skipped", .job),
        (merge, f.tree, f.build, .merge),
        (merge, f.base, f.head, .merge),
        ("actions/runs/63", "run_attempt\":2", "run_attempt\":3", .run),
        ("actions/runs/63", "success", "failure", .run),
    ]
    for (path, original, replacement, reason) in changes {
        #expect(throws: reason, "\(path) changed \(original)") {
            try f.verify { entries in
                entries[path] = entries[path]?.replacingOccurrences(of: original, with: replacement)
            }
        }
    }
}

@Test func missingDuplicatedOrUnreadableEvidenceIsNotReused() throws {
    let f = Fixture()
    #expect(throws: Mismatch.request) { try f.verify { $0[f.artifacts] = nil } }
    #expect(throws: Mismatch.receipt) {
        try f.verify { $0[f.artifacts] = #"{"total_count":0,"artifacts":[]}"# }
    }
    #expect(throws: Mismatch.receipt) {
        try f.verify { entries in
            let item = entries[f.artifacts]!.split(separator: "[", maxSplits: 1)[1].dropLast(2)
            entries[f.artifacts] = #"{"total_count":2,"artifacts":[\#(item),\#(item)]}"#
        }
    }
    #expect(throws: DecodingError.self) { try f.verify { $0[f.jobs] = "broken" } }
}
