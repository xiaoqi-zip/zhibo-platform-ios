import XCTest
@testable import ZhiBoPlatform

final class PlaylistSequencerTests: XCTestCase {
    func testSequentialStopsAtEndWithoutLoop() {
        var sequencer = PlaylistSequencer()
        XCTAssertEqual(sequencer.nextIndex(itemCount: 3, mode: .sequential, loop: false), 0)
        XCTAssertEqual(sequencer.nextIndex(itemCount: 3, mode: .sequential, loop: false), 1)
        XCTAssertEqual(sequencer.nextIndex(itemCount: 3, mode: .sequential, loop: false), 2)
        XCTAssertNil(sequencer.nextIndex(itemCount: 3, mode: .sequential, loop: false))
    }

    func testSequentialWrapsWithLoop() {
        var sequencer = PlaylistSequencer()
        XCTAssertEqual(sequencer.nextIndex(itemCount: 3, mode: .sequential, loop: true), 0)
        XCTAssertEqual(sequencer.nextIndex(itemCount: 3, mode: .sequential, loop: true), 1)
        XCTAssertEqual(sequencer.nextIndex(itemCount: 3, mode: .sequential, loop: true), 2)
        XCTAssertEqual(sequencer.nextIndex(itemCount: 3, mode: .sequential, loop: true), 0)
    }

    func testRandomVisitsEveryItemBeforeStopping() {
        var sequencer = PlaylistSequencer()
        var visited: [Int] = []
        while let index = sequencer.nextIndex(itemCount: 4, mode: .random, loop: false, randomPick: { _ in 0 }) {
            visited.append(index)
        }
        XCTAssertEqual(visited, [0, 1, 2, 3])
        XCTAssertEqual(Set(visited).count, 4)
    }

    func testRandomStartsNewCycleWhenLooping() {
        var sequencer = PlaylistSequencer()
        XCTAssertEqual(sequencer.nextIndex(itemCount: 2, mode: .random, loop: true, randomPick: { _ in 0 }), 0)
        XCTAssertEqual(sequencer.nextIndex(itemCount: 2, mode: .random, loop: true, randomPick: { _ in 0 }), 1)
        XCTAssertEqual(sequencer.nextIndex(itemCount: 2, mode: .random, loop: true, randomPick: { _ in 0 }), 0)
    }

    func testEmptyPlaylistStops() {
        var sequencer = PlaylistSequencer()
        XCTAssertNil(sequencer.nextIndex(itemCount: 0, mode: .sequential, loop: true))
        XCTAssertNil(sequencer.nextIndex(itemCount: 0, mode: .random, loop: true))
    }
}
