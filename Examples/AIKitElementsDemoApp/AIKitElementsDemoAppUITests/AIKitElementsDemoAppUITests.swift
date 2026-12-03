//
//  AIKitElementsDemoAppUITests.swift
//  AIKitElementsDemoAppUITests
//
//  Created by Juan Carlos on 12/26/25.
//

import XCTest

final class AIKitElementsDemoAppUITests: XCTestCase {

    override func setUpWithError() throws {
        // Put setup code here. This method is called before the invocation of each test method in the class.

        // In UI tests it is usually best to stop immediately when a failure occurs.
        continueAfterFailure = false

        // In UI tests it’s important to set the initial state - such as interface orientation - required for your tests before they run. The setUp method is a good place to do this.
    }

    override func tearDownWithError() throws {
        // Put teardown code here. This method is called after the invocation of each test method in the class.
    }

    #if os(iOS)
    @MainActor
    func testChatSheet_keyboardOpenKeepsLatestMessagePinnedRightAboveComposer() throws {
        let app = XCUIApplication()
        app.launch()

        let sheetDemoButton = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "Chat Sheet Demo")).firstMatch
        XCTAssertTrue(sheetDemoButton.waitForExistence(timeout: 10))
        sheetDemoButton.tap()

        let presentButton = app.buttons["Present sheet"]
        XCTAssertTrue(presentButton.waitForExistence(timeout: 5))
        presentButton.tap()

        let composer = app.textViews["Message"]
        XCTAssertTrue(composer.waitForExistence(timeout: 5))
        let lastRow = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "status 36 step 2")).firstMatch
        XCTAssertTrue(lastRow.waitForExistence(timeout: 5))
        let restComposerMinY = composer.frame.minY

        // Tap composer to raise the real iOS software keyboard inside the sheet.
        composer.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "Expected software keyboard to open")
        // Allow sheet expansion + keyboard animation to settle.
        Thread.sleep(forTimeInterval: 0.8)

        let navBar = app.navigationBars["Chat Sheet"]
        XCTAssertTrue(navBar.exists)
        XCTAssertLessThan(composer.frame.minY, restComposerMinY - 150, "Expected keyboard to lift composer")
        XCTAssertFalse(app.buttons["Scroll to latest"].exists, "Opening keyboard while pinned must not lose follow")
        XCTAssertTrue(lastRow.exists)
        XCTAssertGreaterThanOrEqual(
            lastRow.frame.minY,
            navBar.frame.maxY - 8,
            "Last row was pushed behind the navigation bar (minY=\(lastRow.frame.minY), navMaxY=\(navBar.frame.maxY))"
        )
        let gapToComposer = composer.frame.minY - lastRow.frame.maxY
        XCTAssertGreaterThanOrEqual(gapToComposer, 0, "Last row overlaps composer (gap=\(gapToComposer))")
        XCTAssertLessThanOrEqual(
            gapToComposer,
            110,
            "Excess bottom content inset pushed last row away from composer (gap=\(gapToComposer))"
        )
    }

    @MainActor
    func testLongChat_keyboardOpenKeepsLatestMessagePinnedRightAboveComposer() throws {
        let app = XCUIApplication()
        app.launch()

        let longChatButton = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "Long Chat Demo")).firstMatch
        XCTAssertTrue(longChatButton.waitForExistence(timeout: 10))
        longChatButton.tap()

        let composer = app.textViews["Message"]
        XCTAssertTrue(composer.waitForExistence(timeout: 5))
        let lastRow = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", "render it as a single card")).firstMatch
        XCTAssertTrue(lastRow.waitForExistence(timeout: 5))
        let restComposerMinY = composer.frame.minY

        composer.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "Expected software keyboard to open")
        Thread.sleep(forTimeInterval: 0.8)

        let navBar = app.navigationBars["Long Chat Demo"]
        XCTAssertTrue(navBar.exists)
        XCTAssertLessThan(composer.frame.minY, restComposerMinY - 150, "Expected keyboard to lift composer")
        XCTAssertFalse(app.buttons["Scroll to latest"].exists, "Opening keyboard while pinned must not lose follow")
        XCTAssertTrue(lastRow.exists)
        XCTAssertGreaterThanOrEqual(
            lastRow.frame.minY,
            navBar.frame.maxY - 8,
            "Last row was pushed behind the navigation bar (minY=\(lastRow.frame.minY), navMaxY=\(navBar.frame.maxY))"
        )
        let gapToComposer = composer.frame.minY - lastRow.frame.maxY
        XCTAssertGreaterThanOrEqual(gapToComposer, 0, "Last row overlaps composer (gap=\(gapToComposer))")
        XCTAssertLessThanOrEqual(
            gapToComposer,
            110,
            "Excess bottom content inset pushed last row away from composer (gap=\(gapToComposer))"
        )
    }
    #endif

    @MainActor
    func testExample() throws {
        // UI tests must launch the application that they test.
        let app = XCUIApplication()
        app.launch()

        // Use XCTAssert and related functions to verify your tests produce the correct results.
    }

    @MainActor
    func testLaunchPerformance() throws {
        // This measures how long it takes to launch your application.
        measure(metrics: [XCTApplicationLaunchMetric()]) {
            XCUIApplication().launch()
        }
    }
}
