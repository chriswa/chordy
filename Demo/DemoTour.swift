import XCTest

/// Taps through the app for the demo video, at a pace worth watching.
/// scripts/record-demo.sh sets up the simulator, records the screen while
/// this runs, and cuts the video at the marks it writes.
///
/// Each mark is a line "name seconds" (Unix time) in the file named by
/// DEMO_MARKS, so the edit can find the moments it needs.
final class DemoTour: XCTestCase {
    let app = XCUIApplication()
    var marks: FileHandle?

    func mark(_ name: String) {
        let line = "\(name) \(Date().timeIntervalSince1970)\n"
        marks?.write(Data(line.utf8))
    }

    func pause(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    func wait(_ element: XCUIElement, _ timeout: Double = 20, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: timeout), "No \(element)", file: file, line: line)
    }

    func testTour() throws {
        continueAfterFailure = false
        if let path = ProcessInfo.processInfo.environment["DEMO_MARKS"] {
            FileManager.default.createFile(atPath: path, contents: nil)
            marks = FileHandle(forWritingAtPath: path)
        }
        app.launchArguments = ["-localProfile", "-fakeSinging", "-autoListen", "NO"]
        app.launch()

        // The library.
        let song = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Brown Eyed Girl'")).firstMatch
        wait(song)
        pause(1)
        mark("list")
        pause(3)

        // Add a song: search, pick one, and it's on its way.
        app.buttons["Add song"].tap()
        mark("add")
        let field = app.textFields.firstMatch
        wait(field)
        pause(0.8)
        field.typeText("dont stop believin")
        pause(0.6)
        mark("search")
        field.typeText("\n")
        let journey = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Journey'")).firstMatch
        wait(journey, 330)
        mark("results")
        pause(2)
        journey.tap()
        mark("picked")
        pause(1.5)
        app.buttons["Done"].tap()
        mark("adding")
        let added = app.buttons.matching(NSPredicate(format: "label CONTAINS \"Don't Stop\"")).firstMatch
        wait(added, 330)
        mark("added")
        pause(2)

        // The song comes in a key full of barre chords. The heart moves it
        // to the key with the most favorite chords.
        added.tap()
        mark("song")
        pause(4)
        app.buttons["Change key"].tap()
        mark("keys")
        pause(1.5)
        app.buttons["Next key for your favorite chords"].tap()
        mark("heart")
        pause(3.5)
        app.buttons["Close key controls"].tap()
        pause(1.2)

        // Sing: it follows along and scrolls, hands free.
        app.buttons["Listen"].tap()
        mark("sing")
        pause(24)
        app.buttons["Stop listening"].tap()
        mark("sung")
        pause(1)

        // A chord, on guitar and ukulele.
        let g = app.staticTexts.matching(NSPredicate(format: "label == 'G'")).allElementsBoundByIndex
            .filter { $0.isHittable }
            .min { abs($0.frame.midY - 400) < abs($1.frame.midY - 400) }
        try XCTUnwrap(g).tap()
        mark("chord")
        pause(2.5)
        app.buttons["Ukulele"].tap()
        mark("ukulele")
        pause(2.5)
        app.buttons["Guitar"].tap()
        pause(1.5)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        pause(0.8)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        pause(1.2)

        // Favorites, and the explorer: love a new chord, and build your own
        // fingering of it.
        app.buttons["Chords"].tap()
        mark("favorites")
        pause(3.5)
        app.buttons["Explore chords"].tap()
        mark("explore")
        pause(1.5)
        app.buttons["maj7"].tap()
        pause(1.5)
        app.buttons["Not a favorite"].tap()
        mark("loved")
        pause(1.5)
        app.segmentedControls.element(boundBy: 1).buttons["Custom"].tap()
        mark("build")
        pause(1.5)
        try build([(1, 3), (2, 2), (3, 0), (4, 0), (5, 0)])   // x32000
        pause(2.5)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        mark("end")
        pause(4)
        mark("done")
    }

    /// Taps notes on the build-your-own fretboard: (string, fret), strings
    /// from the low one. Finds the board from where its note buttons are.
    func build(_ notes: [(Int, Int)]) throws {
        let tones = app.staticTexts.matching(NSPredicate(format: "label IN {'R', '3', '5', '7'}"))
            .allElementsBoundByIndex.map(\.frame).filter { $0.width > 20 && $0.width < 50 }
        var xs: [CGFloat] = []   // one per string
        for x in tones.map(\.midX).sorted() where xs.last.map({ x - $0 > 10 }) ?? true { xs.append(x) }
        // Open strings sit in their own row above the nut (ChordView's FretboardView).
        let open = try XCTUnwrap(tones.map(\.midY).min())
        let nut = open + 23   // the open row is 46 high, centred 23 above the nut
        for (string, fret) in notes {
            let y = fret == 0 ? open : nut + (CGFloat(fret) - 0.5) * 46
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: xs[string], dy: y)).tap()
            pause(0.7)
        }
    }
}
