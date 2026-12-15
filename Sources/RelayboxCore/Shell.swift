import Foundation

/// Runs a child process and captures stdout and stderr.
///
/// Both pipes are drained at the same time: stderr on a background queue while stdout is read here. Reading one
/// pipe to its end before touching the other deadlocks as soon as the child writes more than the pipe buffer
/// (about 64 KB) to the other one – e.g. `codex exec` (progress on stderr) or a first `git fetch` of many refs.
public enum Shell {
    #if !os(iOS)
    public static func run(executable: String, arguments: [String], cwd: String? = nil) -> GitSync.ShellResult {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = arguments
        if let cwd { p.currentDirectoryURL = URL(fileURLWithPath: cwd) }
        let outPipe = Pipe()
        let errPipe = Pipe()
        p.standardOutput = outPipe
        p.standardError = errPipe
        do {
            try p.run()
        } catch {
            return GitSync.ShellResult(exitCode: -1, stdout: "", stderr: error.localizedDescription)
        }
        let errBox = DataBox()
        let errHandle = errPipe.fileHandleForReading
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .utility).async {
            errBox.data = errHandle.readDataToEndOfFile()
            done.signal()
        }
        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        done.wait()
        p.waitUntilExit()
        return GitSync.ShellResult(
            exitCode: p.terminationStatus,
            stdout: String(decoding: outData, as: UTF8.self),
            stderr: String(decoding: errBox.data, as: UTF8.self)
        )
    }
    #endif

    private final class DataBox: @unchecked Sendable {
        var data = Data()
    }
}
