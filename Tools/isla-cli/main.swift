import Foundation
import IslaCore

// `isla-cli`: the small command-line side of Isla, bundled inside Isla.app.
//
//   isla-cli hook <agent> <event> [--blocking] [--timeout <seconds>]
//       Run by an agent as its hook command. Forwards the hook's stdin JSON to Isla and, for
//       blocking events, prints Isla's decision. If Isla isn't running or doesn't answer in
//       time it prints nothing and exits 0, so the agent behaves exactly as without Isla.
//   isla-cli version

let arguments = Array(CommandLine.arguments.dropFirst())

func value(after flag: String) -> String? {
    guard let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1) else { return nil }
    return arguments[index + 1]
}

func runHook() -> Int32 {
    guard arguments.count >= 3 else {
        FileHandle.standardError.write(Data("usage: isla-cli hook <agent> <event> [--blocking] [--timeout <seconds>]\n".utf8))
        return 0
    }
    // Kill switch: ISLA_SKIP_HOOKS=1 makes every hook a no-op.
    if let skip = ProcessInfo.processInfo.environment["ISLA_SKIP_HOOKS"]?.lowercased(), ["1", "true", "yes", "on"].contains(skip) {
        return 0
    }
    let input = FileHandle.standardInput.readDataToEndOfFile()
    let ancestors = ProcessLineage.chain(from: getppid())
    let envelope = HookEnvelope(
        agent: arguments[1],
        event: arguments[2],
        blocking: arguments.contains("--blocking"),
        payload: JSONValue.parse(input) ?? .string(String(decoding: input, as: UTF8.self)),
        context: HookContext(
            parentPID: getppid(),
            ancestors: ancestors,
            cwd: FileManager.default.currentDirectoryPath,
            tty: ProcessLineage.firstTTY(in: ancestors),
            environment: HookContext.filter(ProcessInfo.processInfo.environment)
        )
    )
    // A blocking call waits as long as the agent does (Claude allows a day); the rest never wait.
    let timeout = value(after: "--timeout").flatMap(TimeInterval.init) ?? (envelope.blocking ? 86_400 : 5)
    guard let reply = HookClient.send(envelope, socketPath: IslaPaths.socket().path, timeout: timeout) else { return 0 }
    if !reply.stdout.isEmpty { FileHandle.standardOutput.write(Data(reply.stdout.utf8)) }
    return reply.exitCode
}

switch arguments.first {
case "hook":
    exit(runHook())
case "version", "--version":
    print(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev")
default:
    print("""
    isla-cli — the command-line side of Isla

      isla-cli hook <agent> <event> [--blocking] [--timeout <seconds>]
      isla-cli version
    """)
}
