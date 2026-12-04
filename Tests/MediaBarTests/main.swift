import Foundation
import MediaBarLib

@MainActor
final class TestSuite {
    private var passed = 0
    private var failed = 0

    func expect(_ condition: Bool, _ message: String, file: StaticString = #file, line: UInt = #line) {
        if condition {
            passed += 1
        } else {
            failed += 1
            fputs("FAIL [\(file):\(line)]: \(message)\n", stderr)
        }
    }

    func expectEqual<T: Equatable>(_ actual: T, _ expected: T, _ message: String = "", file: StaticString = #file, line: UInt = #line) {
        if actual == expected {
            passed += 1
        } else {
            failed += 1
            let detail = message.isEmpty ? "" : " (\(message))"
            fputs("FAIL [\(file):\(line)]: expected \(expected), got \(actual)\(detail)\n", stderr)
        }
    }

    func finish() -> Never {
        print("MediaBarTestRunner: \(passed) assertions passed, \(failed) failed.")
        exit(failed == 0 ? 0 : 1)
    }
}

@MainActor
func runAllTests() {
    let suite = TestSuite()
    runTrackInfoTests(suite)
    runTitleParserTests(suite)
    runMediaStateResolverTests(suite)
    runLyricsParserTests(suite)
    runTextRomanizerTests(suite)
    suite.finish()
}

runAllTests()
