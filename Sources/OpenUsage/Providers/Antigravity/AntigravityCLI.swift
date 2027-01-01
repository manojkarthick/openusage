import Foundation

/// Runs the official `agy usage --json` CLI command using the user's active local `agy` login.
struct AntigravityCLI: Sendable {
    var processRunner: any ProcessRunning
    var executable: @Sendable () -> URL?
    var timeout: TimeInterval

    init(
        processRunner: any ProcessRunning = SystemProcessRunner(),
        executable: @escaping @Sendable () -> URL? = { Self.findExecutable() },
        timeout: TimeInterval = 30
    ) {
        self.processRunner = processRunner
        self.executable = executable
        self.timeout = timeout
    }

    static func findExecutable(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        systemRoot: URL = URL(filePath: "/")
    ) -> URL? {
        let mise = home.appending(path: ".local/share/mise/installs/antigravity-cli")
        return [
            home.appending(path: ".local/bin/agy"),
            systemRoot.appending(path: "opt/homebrew/bin/agy"),
            systemRoot.appending(path: "usr/local/bin/agy"),
            mise.appending(path: "global/agy"),
            mise.appending(path: "latest/agy")
        ].first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    var isInstalled: Bool {
        executable() != nil
    }

    func usage() throws -> Data {
        guard let executableURL = executable() else {
            throw AntigravityError.cliNotInstalled
        }

        let result: ProcessResult
        do {
            result = try processRunner.run(
                executable: executableURL.path,
                arguments: ["usage", "--json"],
                environment: ["AGY_CLI_DISABLE_AUTO_UPDATE": "true"],
                timeout: timeout
            )
        } catch let error as ProcessRunnerError {
            AppLog.error(LogTag.plugin("antigravity"), "agy usage timed out: \(error.localizedDescription)")
            throw AntigravityError.unavailable
        } catch {
            AppLog.error(LogTag.plugin("antigravity"), "agy usage failed to launch: \(error.localizedDescription)")
            throw AntigravityError.cliNotInstalled
        }

        guard result.succeeded else {
            let stderr = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            if stderr.contains(#"unexpected argument "usage""#) {
                AppLog.warn(LogTag.plugin("antigravity"), "agy does not support the `usage` subcommand")
                throw AntigravityError.cliNotInstalled
            }
            if stderr.contains("Please sign in to view account usage") {
                AppLog.info(LogTag.plugin("antigravity"), "agy reported not signed in")
                throw AntigravityError.notSignedIn
            }
            AppLog.error(LogTag.plugin("antigravity"), "agy usage exited \(result.exitCode): \(stderr)")
            throw AntigravityError.unavailable
        }

        return Data(result.stdout.utf8)
    }
}
