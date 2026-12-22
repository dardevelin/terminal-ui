#if canImport(Glibc)
import Glibc
#else
import Darwin
#endif
import Testing
@testable import TerminalUI

// Standard output may be non-blocking though the app never asked: the flag
// belongs to the open file, which every program on the terminal shares. A
// frame larger than the terminal's buffer then lost its tail, and the next
// frame, compared with what should have been drawn, never sent it again.

@Suite("All of a frame reaches the terminal")
struct TerminalOutputTests {

    private struct Pipe {
        let readEnd: Int32
        let writeEnd: Int32

        /// A pipe whose write end does not block.
        init() {
            var ends: [Int32] = [0, 0]
            _ = pipe(&ends)
            readEnd = ends[0]
            writeEnd = ends[1]
            _ = fcntl(writeEnd, F_SETFL, fcntl(writeEnd, F_GETFL) | O_NONBLOCK)
        }
    }

    /// More than any pipe holds, so the writer must wait for the reader.
    private static let frame = (0..<1_000_000).map { UInt8(truncatingIfNeeded: $0) }

    @Test func aFrameLargerThanTheTerminalsBufferArrivesWhole() async {
        let pipe = Pipe()
        let reader = BlockingThread(name: "slow terminal") { () -> [UInt8] in
            var received: [UInt8] = []
            var chunk = [UInt8](repeating: 0, count: 65_536)
            while case let count = read(pipe.readEnd, &chunk, chunk.count), count > 0 {
                received += chunk[..<count]
            }
            return received
        }
        let writer = BlockingThread(name: "frame writer") {
            var output = OutputBuffer()
            Self.frame.withUnsafeBufferPointer { output.write($0) }
            output.flush(to: pipe.writeEnd)
            close(pipe.writeEnd)
        }
        await writer.value
        #expect(await reader.value == Self.frame)
        close(pipe.readEnd)
    }

    /// Cleanup on the way out of a signal gives up on a terminal that is
    /// paused, rather than keep a process that was told to stop.
    @Test func aWriterWithPatienceGivesUpOnATerminalThatTakesNothing() async {
        let pipe = Pipe()
        let isWhole = await BlockingThread(name: "impatient writer") {
            Self.frame.withUnsafeBytes { posixWriteAll(pipe.writeEnd, $0.baseAddress!, $0.count, patience: 10) }
        }.value
        #expect(!isWhole)
        close(pipe.readEnd)
        close(pipe.writeEnd)
    }

    /// The handler for a stack overflow cannot run on the stack that ran out.
    @Test func aFatalSignalIsHandledOnAStackOfItsOwn() async {
        let (flags, hasStack) = await BlockingThread(name: "alternate stack") { () -> (Int32, Bool) in
            Terminal.installSignalCleanup()
            var action = sigaction()
            _ = sigaction(SIGSEGV, nil, &action)
            var stack = stack_t()
            _ = sigaltstack(nil, &stack)
            return (action.sa_flags, stack.ss_flags & Int32(SS_DISABLE) == 0)
        }.value
        #expect(flags & Int32(SA_ONSTACK) != 0)
        #expect(hasStack)
    }

    /// The stack is one thread's, and on Linux the main actor leaves the
    /// thread the app started on.
    @Test func eachThreadTheLoopRunsOnHasAStackOfItsOwn() async {
        func stackAfterAsking() async -> UInt {
            await BlockingThread(name: "frame loop") { () -> UInt in
                giveThreadAlternateSignalStack()
                giveThreadAlternateSignalStack()
                var stack = stack_t()
                _ = sigaltstack(nil, &stack)
                return stack.ss_flags & Int32(SS_DISABLE) == 0 ? UInt(bitPattern: stack.ss_sp) : 0
            }.value
        }
        for _ in 0..<3 {
            let stack = await stackAfterAsking()
            #expect(stack != 0)
        }
    }
}
