import Foundation

enum Shell {
    @discardableResult
    static func run(_ tool: String, _ arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        try process.run()
        // Drain both pipes before waiting: a full pipe would block the tool forever.
        let collected = Collected()
        let reading = DispatchGroup()
        reading.enter()
        DispatchQueue.global().async {
            collected.data = out.fileHandleForReading.readDataToEndOfFile()
            reading.leave()
        }
        let errData = err.fileHandleForReading.readDataToEndOfFile()
        reading.wait()
        let outData = collected.data
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let message = String(decoding: errData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw UpdaterError.toolFailed(tool: tool, status: process.terminationStatus, message: message)
        }
        return String(decoding: outData, as: UTF8.self)
    }
}

private final class Collected: @unchecked Sendable {
    var data = Data()
}

extension NSLock {
    func locked<T>(_ body: () throws -> T) rethrows -> T {
        lock()
        defer { unlock() }
        return try body()
    }
}
