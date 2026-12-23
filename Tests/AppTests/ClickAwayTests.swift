import AppKit
import Testing
@testable import nagent_worker_gui

struct ClickAwayTests {
    let item = NSRect(x: 100, y: 1000, width: 40, height: 24)

    @Test func aPressOnTheItemIsLeftToItsAction() {
        var c = ClickAway()
        for p in [NSPoint(x: 120, y: 1010), NSPoint(x: 120, y: 1024), NSPoint(x: 100, y: 1000)] {
            let closes = c.closes(at: 1, pointer: p, item: item)
            #expect(!closes)
        }
        #expect(!c.isSameClick(at: 1), "the action closes; it must not be held back")
    }

    @Test func aRightClickOnTheItemCloses() {
        var c = ClickAway()
        let closes = c.closes(at: 1, pointer: NSPoint(x: 120, y: 1010), item: item, rightClick: true)
        #expect(closes, "the item's action does not run for it")
    }

    @Test func aClickElsewhereCloses() {
        var c = ClickAway()
        #expect(!c.isSameClick(at: 0))
        let elsewhere = c.closes(at: 10, pointer: NSPoint(x: 120, y: 900), item: item)
        #expect(elsewhere)
        #expect(c.isSameClick(at: 10.2), "the item in another display's menu bar")
        #expect(!c.isSameClick(at: 10.5))
        let unknown = c.closes(at: 20, pointer: .zero, item: nil)
        #expect(unknown)
    }
}
