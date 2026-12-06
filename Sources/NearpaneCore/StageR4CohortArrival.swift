import Darwin
import Foundation

/// The owner replies from a kernel-identified local socket with its three current document numbers.
enum StageR4CohortArrival {
    private struct Query: Codable { let nonce, challenge: UUID; let sequence: Int }
    private struct Reply: Decodable {
        let nonce, challenge: UUID, sequence: Int, pid: Int32, birth: UInt64, index: Int, number: UInt32
        let originalNumbers: [UInt32]
    }

    static func confirm(request: StageR4CohortAdmission.Request, fixture: StageR4CohortAdmission.Fixture,
                                   sequence: Int, number: UInt32) throws -> Bool {
        let query = Query(nonce:request.nonce,challenge:UUID(),sequence:sequence)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw StageSwitchError.incomplete }
        defer { Darwin.close(fd) }
        var yes: Int32 = 1
        var addr = sockaddr_un()
        let path = Array((fixture.directory + "/arrival.sock").utf8CString)
        guard path.count <= MemoryLayout.size(ofValue: addr.sun_path),
              fcntl(fd,F_SETFD,FD_CLOEXEC) == 0,
              fcntl(fd,F_SETFL,O_NONBLOCK) == 0,
              setsockopt(fd,SOL_SOCKET,SO_NOSIGPIPE,&yes,socklen_t(MemoryLayout.size(ofValue:yes))) == 0 else { return false }
        let end = ProcessInfo.processInfo.systemUptime + 0.35
        func ready(_ event: Int16) -> Bool {
            let ms = Int32(max(0, (end - ProcessInfo.processInfo.systemUptime) * 1000))
            var item = pollfd(fd:fd,events:event,revents:0)
            return ms > 0 && poll(&item,1,ms) == 1 && item.revents & event != 0
        }
        addr.sun_family = sa_family_t(AF_UNIX)
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of:&addr.sun_path) { dest in path.withUnsafeBytes { dest.copyBytes(from:$0) } }
        let connected = withUnsafePointer(to:&addr) {
            $0.withMemoryRebound(to:sockaddr.self,capacity:1) { connect(fd,$0,socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        var peer: Int32 = 0, length = socklen_t(MemoryLayout<Int32>.size)
        var uid: uid_t = 0, gid: gid_t = 0
        if connected != 0 {
            let connectError = errno
            var result: Int32 = 0, bytes = socklen_t(MemoryLayout<Int32>.size)
            guard [EINPROGRESS,EAGAIN].contains(connectError), ready(Int16(POLLOUT)),
                  getsockopt(fd,SOL_SOCKET,SO_ERROR,&result,&bytes) == 0, result == 0 else { return false }
        }
        guard getpeereid(fd,&uid,&gid) == 0, uid == getuid(),
              getsockopt(fd,SOL_LOCAL,LOCAL_PEERPID,&peer,&length) == 0, length == MemoryLayout<Int32>.size, peer == fixture.pid
        else { return false }
        let bytes = try JSONEncoder().encode(query) + Data([10])
        guard bytes.withUnsafeBytes({ write(fd,$0.baseAddress,bytes.count) }) == bytes.count else { return false }
        var reply = Data(), chunk = [UInt8](repeating: 0, count: 512)
        while reply.count < 2048 && reply.last != 10 {
            guard ready(Int16(POLLIN)) else { return false }
            let count = chunk.withUnsafeMutableBytes { read(fd,$0.baseAddress,$0.count) }
            guard count > 0 else { return false }
            reply.append(contentsOf:chunk.prefix(count))
        }
        guard reply.count <= 2048, reply.last == 10, reply.dropLast().firstIndex(of:10) == nil,
              let row = try? JSONDecoder().decode(Reply.self,from:reply) else { return false }
        return row.nonce == query.nonce && row.challenge == query.challenge && row.sequence == sequence
            && row.pid == fixture.pid && row.birth == fixture.birth && row.index == 2 && row.number == number
            && row.originalNumbers == fixture.windows.sorted(by:{ $0.index < $1.index }).map(\.number)
    }
}
