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

    /// `at`: where a tap lands, in points, for the edit to show it.
    func mark(_ name: String, at point: CGPoint? = nil) {
        var line = "\(name) \(Date().timeIntervalSince1970)"
        if let point { line += " \(point.x) \(point.y)" }
        line += "\n"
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
        tap(app.buttons["Add song"], "add")
        let field = app.textFields.firstMatch
        wait(field)
        pause(0.8)
        mark("type")
        field.typeText("dont stop believin")
        pause(0.6)
        mark("search")
        field.typeText("\n")
        let journey = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Journey'")).firstMatch
        wait(journey, 330)
        mark("results")
        pause(2)
        tap(journey, "pick")
        pause(1.5)
        tap(app.buttons["Done"], "adding")
        let added = app.buttons.matching(NSPredicate(format: "label CONTAINS \"Don't Stop\"")).firstMatch
        wait(added, 330)
        mark("added")
        pause(2)

        // The song comes in a key full of barre chords. The heart moves it
        // to the key with the most favorite chords.
        tap(added, "song")
        pause(5)
        tap(app.buttons["Change key"], "keys")
        pause(1.5)
        tap(app.buttons["Next key for your favorite chords"], "heart")
        pause(3.5)
        tap(app.buttons["Close key controls"], "closeKeys")
        pause(1.2)

        // Sing: it follows along and scrolls, hands free.
        tap(app.buttons["Listen"], "sing")
        pause(26)
        tap(app.buttons["Stop listening"], "sung")
        pause(1)

        // A chord, on guitar and ukulele.
        let g = app.staticTexts.matching(NSPredicate(format: "label == 'G'")).allElementsBoundByIndex
            .filter { $0.isHittable }
            .min { abs($0.frame.midY - 400) < abs($1.frame.midY - 400) }
        tap(try XCTUnwrap(g), "chord")
        pause(2.5)
        tap(app.buttons["Ukulele"], "ukulele")
        pause(2.5)
        tap(app.buttons["Guitar"], "guitar")
        pause(1.5)
        tap(app.navigationBars.buttons.element(boundBy: 0), "back")
        pause(0.8)
        tap(app.navigationBars.buttons.element(boundBy: 0), "back2")
        pause(1.2)

        // Favorites, and the explorer: love a new chord, and build your own
        // fingering of it.
        tap(app.buttons["Chords"], "favorites")
        pause(3.5)
        tap(app.buttons["Explore chords"], "explore")
        pause(1.5)
        tap(app.buttons["maj7"], "maj7")
        pause(1.5)
        tap(app.buttons["Not a favorite"], "love")
        pause(1.5)
        tap(app.segmentedControls.element(boundBy: 1).buttons["Custom"], "custom")
        pause(1)
        try build([(1, 3), (2, 2), (3, 0), (4, 0), (5, 0)])   // x32000
        pause(2.5)
        tap(app.navigationBars.buttons.element(boundBy: 0), "end")
        pause(4)
        mark("done")
    }

    /// Marks the moment, then taps (which waits for the app to settle).
    func tap(_ element: XCUIElement, _ name: String) {
        wait(element)
        let f = element.frame
        mark(name, at: CGPoint(x: f.midX, y: f.midY))
        element.tap()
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
        for (i, (string, fret)) in notes.enumerated() {
            let y = fret == 0 ? open : nut + (CGFloat(fret) - 0.5) * 46
            mark(i == 0 ? "build" : "note", at: CGPoint(x: xs[string], y: y))
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: xs[string], dy: y)).tap()
            pause(0.7)
        }
    }
}
