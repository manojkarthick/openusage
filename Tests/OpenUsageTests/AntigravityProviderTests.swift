import XCTest
@testable import OpenUsage

final class AntigravityProviderTests: XCTestCase {
    private func response(_ buckets: String, status: String = "SUCCESS", name: String = "usage") -> Data {
        Data("""
        {"status":"\(status)","command":{"name":"\(name)","data":{"groups":[{"buckets":[\(buckets)]}]}}}
        """.utf8)
    }

    // MARK: - Mapper

    func testParseCLIUsageMapsSharedPoolsInDashboardOrder() throws {
        let data = Data("""
        {"status":"SUCCESS","command":{"name":"usage","data":{"description":"Usage","groups":[
          {"name":"Claude and GPT models","buckets":[
            {"id":"3p-weekly","window":"weekly","remaining_fraction":0.25},
            {"id":"3p-5h","window":"5h","remaining_fraction":0.5,"reset_time":"2026-12-07T01:02:03.123Z"}
          ]},
          {"name":"Gemini Models","buckets":[
            {"id":"gemini-weekly","window":"weekly","remaining_fraction":0},
            {"id":"gemini-5h","window":"5h","remaining_fraction":1,"reset_time":"1970-01-01T00:00:00Z"}
          ]},
          {"name":"Gemini 4 Argon","buckets":[
            {"id":"gemini-argon-wtu-weekly","window":"weekly","remaining_fraction":0.75}
          ]}
        ]}}}
        """.utf8)

        let lines = try AntigravityUsageMapper.parseCLIUsage(data)
        let reset = try XCTUnwrap(OpenUsageISO8601.date(from: "2026-12-07T01:02:03.123Z"))
        XCTAssertEqual(lines, [
            .progress(label: "Session", used: 0, limit: 100, format: .percent, resetsAt: nil, periodDurationMs: MetricPeriod.sessionMs),
            .progress(label: "Weekly", used: 100, limit: 100, format: .percent, resetsAt: nil, periodDurationMs: MetricPeriod.weekMs),
            .progress(label: "Claude", used: 50, limit: 100, format: .percent, resetsAt: reset, periodDurationMs: MetricPeriod.sessionMs),
            .progress(label: "Claude Weekly", used: 75, limit: 100, format: .percent, resetsAt: nil, periodDurationMs: MetricPeriod.weekMs)
        ])
    }

    func testParseCLIUsageIgnoresUnknownAndDisabledBuckets() throws {
        let valid = #"{"id":"gemini-5h","window":"5h","remaining_fraction":1,"reset_time":"2028-02-29T03:02:03.123456+02:00"}"#
        let reset = try XCTUnwrap(OpenUsageISO8601.date(from: "2028-02-29T01:02:03.123Z"))
        for extra in [
            #"{"id":"future","window":{},"disabled":"unknown"}"#,
            #"{"id":"3p-weekly","disabled":true,"remaining_fraction":"unavailable"}"#
        ] {
            XCTAssertEqual(try AntigravityUsageMapper.parseCLIUsage(response("\(valid),\(extra)")), [
                .progress(label: "Session", used: 0, limit: 100, format: .percent, resetsAt: reset, periodDurationMs: MetricPeriod.sessionMs)
            ])
        }
    }

    func testParseCLIUsageRejectsMalformedPayloads() {
        let valid = #"{"id":"gemini-5h","window":"5h","remaining_fraction":0.5}"#
        let invalid: [Data] = [
            Data("not JSON".utf8),
            response(valid, status: "ERROR"),
            response(valid, name: "other"),
            response(""),
            response(#"{"id":"future","window":"weekly","remaining_fraction":1}"#),
            response("\(valid),\(valid)"),
            response(#"{"id":"3p-5h","window":"weekly","remaining_fraction":1}"#),
            response(#"{"id":"3p-5h","window":"5h","remaining_fraction":true}"#),
            response(#"{"id":"3p-5h","window":"5h","remaining_fraction":1.01}"#),
            response(#"{"id":"3p-5h","window":"5h","remaining_fraction":-0.1}"#),
            response(#"{"id":"3p-5h","window":"5h","remaining_fraction":0,"reset_time":"bad"}"#),
            response(#"{"id":"3p-5h","window":"5h","remaining_fraction":0,"reset_time":"2026-02-31T10:30:00Z"}"#),
            response(#"{"id":"3p-5h","window":"5h","remaining_fraction":0,"reset_time":"2026-12-06T10:30:00Zgarbage"}"#),
            response(#"{"id":"3p-5h","window":"5h","remaining_fraction":0,"reset_time":"2026-12-06T24:15:00Z"}"#)
        ]
        for data in invalid {
            XCTAssertThrowsError(try AntigravityUsageMapper.parseCLIUsage(data)) { error in
                XCTAssertEqual(error as? AntigravityError, .invalidResponse)
            }
        }
    }

    // MARK: - CLI

    func testCLIFindExecutablePrefersLocalBinOverHomebrew() throws {
        let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("OpenUsageTests.agy.\(UUID().uuidString)")
        let home = tempRoot.appending(path: "home")
        let system = tempRoot.appending(path: "sys")
        try FileManager.default.createDirectory(at: home.appending(path: ".local/bin"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: system.appending(path: "opt/homebrew/bin"), withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: tempRoot) }

        let homebrew = system.appending(path: "opt/homebrew/bin/agy")
        try Data("#!/bin/sh\n".utf8).write(to: homebrew)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: homebrew.path)

        XCTAssertEqual(AntigravityCLI.findExecutable(home: home, systemRoot: system), homebrew)

        let localBin = home.appending(path: ".local/bin/agy")
        try Data("#!/bin/sh\n".utf8).write(to: localBin)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: localBin.path)

        XCTAssertEqual(AntigravityCLI.findExecutable(home: home, systemRoot: system), localBin)
    }

    func testCLIRunsUsageWithAutoUpdateDisabled() throws {
        let recorder = RecordingProcessRunner(result: ProcessResult(exitCode: 0, stdout: "{}", stderr: ""))
        let cli = AntigravityCLI(
            processRunner: recorder,
            executable: { URL(filePath: "/Users/test/.local/bin/agy") }
        )

        let output = try cli.usage()
        XCTAssertEqual(output, Data("{}".utf8))
        XCTAssertEqual(recorder.lastExecutable, "/Users/test/.local/bin/agy")
        XCTAssertEqual(recorder.lastArguments, ["usage", "--json"])
        XCTAssertEqual(recorder.lastEnvironment, ["AGY_CLI_DISABLE_AUTO_UPDATE": "true"])
    }

    func testCLIMapsFailureModesToAntigravityErrors() {
        let missingCLI = AntigravityCLI(
            processRunner: AntigravityStaticProcessRunner(result: ProcessResult(exitCode: 0, stdout: "", stderr: "")),
            executable: { nil }
        )
        XCTAssertThrowsError(try missingCLI.usage()) { error in
            XCTAssertEqual(error as? AntigravityError, .cliNotInstalled)
        }

        let oldCLI = AntigravityCLI(
            processRunner: AntigravityStaticProcessRunner(
                result: ProcessResult(exitCode: 2, stdout: "", stderr: #"error: unexpected argument "usage""#)
            ),
            executable: { URL(filePath: "/opt/homebrew/bin/agy") }
        )
        XCTAssertThrowsError(try oldCLI.usage()) { error in
            XCTAssertEqual(error as? AntigravityError, .cliNotInstalled)
        }

        let signedOutCLI = AntigravityCLI(
            processRunner: AntigravityStaticProcessRunner(
                result: ProcessResult(
                    exitCode: 1,
                    stdout: "",
                    stderr: "Error: Please sign in to view account usage. Launch the CLI without arguments to sign in."
                )
            ),
            executable: { URL(filePath: "/opt/homebrew/bin/agy") }
        )
        XCTAssertThrowsError(try signedOutCLI.usage()) { error in
            XCTAssertEqual(error as? AntigravityError, .notSignedIn)
        }

        let failingCLI = AntigravityCLI(
            processRunner: AntigravityStaticProcessRunner(
                result: ProcessResult(exitCode: 1, stdout: "", stderr: "network error")
            ),
            executable: { URL(filePath: "/opt/homebrew/bin/agy") }
        )
        XCTAssertThrowsError(try failingCLI.usage()) { error in
            XCTAssertEqual(error as? AntigravityError, .unavailable)
        }

        let timedOutCLI = AntigravityCLI(
            processRunner: ThrowingProcessRunner(error: ProcessRunnerError.timedOut(executable: "agy", timeout: 30)),
            executable: { URL(filePath: "/opt/homebrew/bin/agy") }
        )
        XCTAssertThrowsError(try timedOutCLI.usage()) { error in
            XCTAssertEqual(error as? AntigravityError, .unavailable)
        }
    }

    // MARK: - Provider

    @MainActor
    func testProviderRefreshAndCredentialDetection() async {
        let missingProvider = AntigravityProvider(
            cli: AntigravityCLI(
                processRunner: AntigravityStaticProcessRunner(result: ProcessResult(exitCode: 0, stdout: "", stderr: "")),
                executable: { nil }
            ),
            dbUsageScanner: AntigravityDbUsageScanner(conversationsDirectories: { ["/nonexistent-antigravity-tests"] })
        )
        let missingDetected = await missingProvider.hasLocalCredentials()
        XCTAssertFalse(missingDetected)
        let missingSnapshot = await missingProvider.refresh()
        XCTAssertEqual(missingSnapshot.errorCategory, .notAvailable)

        let payload = """
        {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[
          {"name":"Gemini Models","buckets":[
            {"id":"gemini-5h","window":"5h","remaining_fraction":0.95,"reset_time":"2027-01-01T15:21:43Z"},
            {"id":"gemini-weekly","window":"weekly","remaining_fraction":0.99,"reset_time":"2027-01-08T10:21:43Z"}
          ]},
          {"name":"Claude and GPT models","buckets":[
            {"id":"3p-5h","window":"5h","remaining_fraction":1},
            {"id":"3p-weekly","window":"weekly","remaining_fraction":1}
          ]}
        ]}}}
        """
        let okProvider = AntigravityProvider(
            cli: AntigravityCLI(
                processRunner: AntigravityStaticProcessRunner(result: ProcessResult(exitCode: 0, stdout: payload, stderr: "")),
                executable: { URL(filePath: "/Users/test/.local/bin/agy") }
            ),
            dbUsageScanner: AntigravityDbUsageScanner(conversationsDirectories: { ["/nonexistent-antigravity-tests"] })
        )
        let okDetected = await okProvider.hasLocalCredentials()
        XCTAssertTrue(okDetected)
        let snapshot = await okProvider.refresh()
        XCTAssertNil(snapshot.errorCategory)
        XCTAssertNil(snapshot.plan)
        XCTAssertEqual(snapshot.lines.map(\.label), ["Session", "Weekly", "Claude", "Claude Weekly"])
    }
}

struct AntigravityStaticProcessRunner: ProcessRunning {
    let result: ProcessResult

    func run(
        executable: String,
        arguments: [String],
        environment: [String: String],
        timeout: TimeInterval
    ) throws -> ProcessResult {
        result
    }
}

private final class RecordingProcessRunner: ProcessRunning, @unchecked Sendable {
    let result: ProcessResult
    private(set) var lastExecutable: String?
    private(set) var lastArguments: [String] = []
    private(set) var lastEnvironment: [String: String] = [:]

    init(result: ProcessResult) {
        self.result = result
    }

    func run(
        executable: String,
        arguments: [String],
        environment: [String: String],
        timeout: TimeInterval
    ) throws -> ProcessResult {
        lastExecutable = executable
        lastArguments = arguments
        lastEnvironment = environment
        return result
    }
}

private struct ThrowingProcessRunner: ProcessRunning {
    let error: Error

    func run(
        executable: String,
        arguments: [String],
        environment: [String: String],
        timeout: TimeInterval
    ) throws -> ProcessResult {
        throw error
    }
}
