import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Serves tools on a Unix socket that only this user can open.
public final class SocketServer: @unchecked Sendable {
    public let path: String
    private let server: ToolServer
    private let listener: Int32

    public init(path: String, server: ToolServer) throws {
        self.path = path
        self.server = server
        #if canImport(Darwin)
        listener = socket(AF_UNIX, SOCK_STREAM, 0)
        #else
        listener = socket(AF_UNIX, Int32(SOCK_STREAM.rawValue), 0)
        #endif
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard listener >= 0, bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { throw CocoaError(.fileWriteUnknown) }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        // A child process holding the socket open would keep it alive after the app quits.
        _ = fcntl(listener, F_SETFD, FD_CLOEXEC)
        unlink(path)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listener, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard bound == 0, chmod(path, 0o600) == 0, listen(listener, 4) == 0 else {
            close(listener)
            throw CocoaError(.fileWriteUnknown)
        }
        Thread.detachNewThread { [self] in acceptLoop() }
    }

    private func acceptLoop() {
        while true {
            let client = accept(listener, nil, nil)
            if client >= 0 {
                _ = fcntl(client, F_SETFD, FD_CLOEXEC)
                Thread.detachNewThread { [self] in serve(client) }
            } else if errno != EINTR && errno != ECONNABORTED {
                return
            }
        }
    }

    /// Runs on its own thread, one request at a time.
    private func serve(_ client: Int32) {
        defer { close(client) }
        var lines = LineBuffer()
        var chunk = [UInt8](repeating: 0, count: 16_384)
        while true {
            let count = read(client, &chunk, chunk.count)
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { return }
            for line in lines.add(Data(chunk[0..<count])) {
                let done = DispatchSemaphore(value: 0)
                let box = Box()
                Task { [server] in
                    box.data = await server.reply(to: line)
                    done.signal()
                }
                done.wait()
                guard let reply = box.data else { continue }
                var sent = 0
                while sent < reply.count {
                    let n = reply.withUnsafeBytes { write(client, $0.baseAddress! + sent, reply.count - sent) }
                    if n < 0 && errno == EINTR { continue }
                    guard n > 0 else { return }
                    sent += n
                }
            }
        }
    }

    private final class Box: @unchecked Sendable { var data: Data? }
}

/// Splits a byte stream into lines.
public struct LineBuffer: Sendable {
    private var buffer = Data()
    /// No line ends before this. A picture is a single line of megabytes that comes in small pieces, and looking through all of it again for each takes seconds.
    private var searched = 0
    public init() {}

    public mutating func add(_ data: Data) -> [Data] {
        buffer.append(data)
        var lines: [Data] = [], start = buffer.startIndex, from = start + searched
        while let newline = buffer[from...].firstIndex(of: 0x0A) {
            lines.append(Data(buffer[start..<newline]))
            start = newline + 1
            from = start
        }
        if !lines.isEmpty { buffer = Data(buffer[start...]) }
        searched = buffer.count
        return lines
    }
}
