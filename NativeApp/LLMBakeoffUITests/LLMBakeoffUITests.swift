import XCTest
import CryptoKit

@MainActor final class LLMBakeoffUITests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    func testNewTestOpensWithQuestionControls() {
        let app = XCUIApplication()
        launch(app)
        XCTAssertTrue(app.staticTexts["New Test"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["Use Saved Question Set…"].exists)
        XCTAssertTrue(app.buttons["Customize…"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["Score automatically with Apple Cloud Shortcut"].exists)
        let summary = app.staticTexts.matching(NSPredicate(format: "value CONTAINS %@", "available")).firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout: 10))
        XCTAssertEqual(app.textFields.element(boundBy: 0).value as? String, "20")
        app.buttons["Customize…"].click()
        XCTAssertTrue(app.staticTexts["Customize Question Sets"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Apply"].exists)
        app.buttons["Cancel"].click()
    }

    func testDefaultProviderSurvivesTemporarySwitchAndRelaunch() {
        let app = XCUIApplication()
        launch(app, host: "http://bakeoff-ui.invalid")
        let runtime = app.popUpButtons["runtime-provider"]
        XCTAssertTrue(runtime.waitForExistence(timeout: 5))
        XCTAssertEqual(runtime.value as? String, "LM Studio")
        app.buttons["Refresh Models"].click()
        let model = app.descendants(matching: .any)["runtime-model-fixture-model"].firstMatch
        XCTAssertTrue(model.waitForExistence(timeout: 5))
        model.click()
        app.typeKey(",", modifierFlags: .command)
        let picker = app.popUpButtons["default-provider"]
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        picker.click()
        app.menuItems["Unsloth Studio"].firstMatch.click()
        app.typeKey("w", modifierFlags: .command)
        XCTAssertEqual(runtime.value as? String, "Unsloth Studio")
        XCTAssertFalse(model.exists)
        XCTAssertFalse(app.buttons["Start Test"].isEnabled)
        runtime.click()
        app.menuItems["LM Studio"].firstMatch.click()
        XCTAssertEqual(runtime.value as? String, "LM Studio")
        app.terminate()
        app.launch()
        ensureMainWindow(app)
        XCTAssertEqual(runtime.value as? String, "Unsloth Studio")
    }

    func testTextZoomChangesLayoutAndPersists() {
        let app = XCUIApplication()
        launch(app, host: "http://bakeoff-ui.invalid")
        let title = app.staticTexts["New Test"]
        let body = app.staticTexts["Number of questions"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        let window = app.windows.containing(.staticText, identifier: "New Test").firstMatch
        checkSetupFits(window)
        let list = app.descendants(matching: .any)["models-list"].firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(list.frame.height, 200)
        let titleHeight = title.frame.height
        let bodyHeight = body.frame.height
        app.typeKey("=", modifierFlags: [.command, .shift])
        XCTAssertGreaterThan(title.frame.height, titleHeight)
        let shifted = title.frame.height
        app.typeKey("=", modifierFlags: .command)
        XCTAssertGreaterThan(title.frame.height, shifted)
        XCTAssertGreaterThan(body.frame.height, bodyHeight)
        let enlarged = title.frame.height
        checkResize(window)
        let resized = window.frame.size
        app.terminate()
        app.launch()
        ensureMainWindow(app)
        XCTAssertEqual(window.frame.width, resized.width, accuracy: 1)
        XCTAssertEqual(window.frame.height, resized.height, accuracy: 1)
        XCTAssertEqual(title.frame.height, enlarged, accuracy: 0.5)
        app.typeKey("-", modifierFlags: .command)
        XCTAssertLessThan(title.frame.height, enlarged)
        app.typeKey("0", modifierFlags: .command)
        XCTAssertEqual(title.frame.height, titleHeight, accuracy: 0.5)
        XCTAssertEqual(body.frame.height, bodyHeight, accuracy: 0.5)
    }

    private func checkSetupFits(_ window: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let lastControl = window.checkBoxes["Reuse compatible cached responses"]
        XCTAssertTrue(lastControl.waitForExistence(timeout: 5), file: file, line: line)
        XCTAssertTrue(lastControl.isHittable, file: file, line: line)
        // Include the form's bottom padding and the footer's top inset.
        XCTAssertLessThanOrEqual(lastControl.frame.maxY + 24 + 12, window.buttons["Start Test"].frame.minY,
                                 file: file, line: line)
    }

    private func checkResize(_ window: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(window.waitForExistence(timeout: 5), file: file, line: line)
        let before = window.frame
        let corner = window.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1))
            .withOffset(CGVector(dx: -2, dy: -2))
        corner.click(forDuration: 0.2, thenDragTo: corner.withOffset(CGVector(dx: -64, dy: -48)))
        XCTAssertLessThan(window.frame.width, before.width, file: file, line: line)
        XCTAssertLessThan(window.frame.height, before.height, file: file, line: line)
    }

    func testSettingsResizeAndZoom() {
        let app = XCUIApplication()
        launch(app, host: "http://bakeoff-ui.invalid")
        app.typeKey(",", modifierFlags: .command)
        let settings = app.windows.containing(.button, identifier: "Choose Folder…").firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        checkResize(settings)
        let explanation = settings.staticTexts.matching(NSPredicate(format: "value BEGINSWITH %@", "The response limit counts")).firstMatch
        XCTAssertTrue(explanation.exists)
        let height = explanation.frame.height
        app.typeKey("=", modifierFlags: [.command, .shift])
        XCTAssertGreaterThan(explanation.frame.height, height)
        app.typeKey("0", modifierFlags: .command)
    }

    func testCustomizeResizeAndZoom() {
        let app = XCUIApplication()
        launch(app, host: "http://bakeoff-ui.invalid")
        app.buttons["Customize…"].click()
        let sheet = app.sheets.firstMatch
        checkResize(sheet)
        let heading = sheet.staticTexts["Customize Question Sets"]
        let height = heading.frame.height
        app.typeKey("=", modifierFlags: [.command, .shift])
        XCTAssertGreaterThan(heading.frame.height, height)
        app.typeKey("0", modifierFlags: .command)
        app.buttons["Cancel"].click()
    }

    func testVisionCorpusScoresLocallyAndRepeatsImages() throws {
        let app = XCUIApplication()
        let root = launch(app, host: "http://bakeoff-ui.invalid")
        let vision = app.radioButtons["Vision"]
        XCTAssertTrue(vision.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(vision.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        vision.click()
        XCTAssertEqual(app.textFields.firstMatch.value as? String, "20")
        XCTAssertTrue(app.buttons["Use All 200"].exists)
        app.buttons["Customize…"].click()
        XCTAssertTrue(app.staticTexts["Customize Question Sets"].waitForExistence(timeout: 5))
        app.buttons["Apply"].click()
        app.buttons["Refresh Models"].click()
        let textOnly = app.descendants(matching: .any)["runtime-model-text-fixture"].firstMatch
        XCTAssertTrue(textOnly.waitForExistence(timeout: 8))
        XCTAssertFalse(textOnly.isEnabled)
        app.descendants(matching: .any)["runtime-model-fixture-model"].firstMatch.click()
        XCTAssertTrue(app.buttons["Start Test"].wait(for: \.isEnabled, toEqual: true, timeout: 5), app.debugDescription)
        app.buttons["Start Test"].click()
        XCTAssertTrue(app.buttons["View Report"].waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertFalse(app.menuButtons["Scoring"].exists)
        app.buttons["View Report"].click()
        XCTAssertTrue(app.staticTexts["LLM Bakeoff Report"].waitForExistence(timeout: 8))
        let window = app.windows.containing(.staticText, identifier: "Rankings").firstMatch
        XCTAssertFalse(app.sheets.firstMatch.exists)
        XCTAssertGreaterThan(window.frame.width, 760)
        XCTAssertGreaterThan(window.frame.height, 560)
        checkResize(window)
        let reportTitle = app.staticTexts["LLM Bakeoff Report"]
        let originalHeight = reportTitle.frame.height
        app.typeKey("=", modifierFlags: .command)
        XCTAssertGreaterThan(reportTitle.frame.height, originalHeight)
        for _ in 0..<5 { app.typeKey("=", modifierFlags: [.command, .shift]) }
        let last = window.staticTexts["Wall rate"].firstMatch
        XCTAssertTrue(last.waitForExistence(timeout: 5))
        XCTAssertLessThanOrEqual(last.frame.maxX, window.frame.maxX)
        XCTAssertGreaterThan(last.frame.minY, window.staticTexts["Combined"].firstMatch.frame.minY)
        app.typeKey("0", modifierFlags: .command)
        app.buttons["Done"].click()
        app.menuButtons["Run"].click()
        app.menuItems["Run This Question Set Again"].click()
        XCTAssertTrue(app.staticTexts["Saved question set"].waitForExistence(timeout: 6))
        app.buttons["Start Test"].click()
        XCTAssertTrue(app.buttons["View Report"].waitForExistence(timeout: 20))
        let runs = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        XCTAssertEqual(runs.count, 2)
        let snapshots = try runs.map { try Data(contentsOf: $0.appending(path: "questions.json")) }
        XCTAssertEqual(snapshots.first, snapshots.last)
    }

    private func preparePhotoCollection(in root: URL, comparison: Bool) throws {
        let folder = root.appending(path: "My Photos")
        try FileManager.default.createDirectory(at: folder.appending(path: "images"), withIntermediateDirectories: true)
        let sample = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "vision/images/c3c0082f9ab37f4b.jpg")
        let image = try Data(contentsOf: sample)
        try image.write(to: folder.appending(path: "images/001.jpg"))
        var item: [String: Any] = [
            "id": "photo-001", "category_slug": "recognition", "image": "001.jpg",
            "sha256": SHA256.hash(data: image).map { String(format: "%02x", $0) }.joined(),
            "text": "Is this a dog? Reply yes or no.", "answer": "yes",
            "evidence": ["human_verified": true, "facts": ["A dog is visible."]] as [String: Any]
        ]
        if comparison {
            let other = try Data(contentsOf: sample.deletingLastPathComponent().appending(path: "03a860a903b04a3b.jpg"))
            try other.write(to: folder.appending(path: "images/002.jpg"))
            item["category_slug"] = "comparison"
            item["text"] = "Are these two images different?"
            item["second_image"] = "002.jpg"
            item["second_sha256"] = SHA256.hash(data: other).map { String(format: "%02x", $0) }.joined()
        }
        let metadata: [String: Any] = ["format": "bakeoff-my-photos-v1", "items": [item]]
        try JSONSerialization.data(withJSONObject: metadata).write(to: folder.appending(path: "metadata.json"))
    }

    private func chooseDataFolder(_ app: XCUIApplication, _ destination: URL) {
        app.typeKey(",", modifierFlags: .command)
        XCTAssertTrue(app.buttons["Choose Folder…"].waitForExistence(timeout: 5))
        app.buttons["Choose Folder…"].click()
        app.typeKey("g", modifierFlags: [.command, .shift])
        app.typeText(destination.path)
        app.typeKey(.return, modifierFlags: [])
        let open = app.buttons["OKButton"]
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        open.click()
        app.typeKey("w", modifierFlags: .command)
    }

    private func runPersonalPhotos(_ app: XCUIApplication) {
        let vision = app.radioButtons["Vision"]
        XCTAssertTrue(vision.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        vision.click()
        XCTAssertTrue(app.buttons["Use All 200"].exists)
        app.buttons["Use My Photos"].click()
        XCTAssertTrue(app.buttons["Use All 1"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(app.textFields.firstMatch.value as? String, "1")
        app.buttons["Refresh Models"].click()
        let model = app.descendants(matching: .any)["runtime-model-fixture-model"].firstMatch
        XCTAssertTrue(model.waitForExistence(timeout: 10))
        model.click()
        XCTAssertTrue(app.buttons["Start Test"].wait(for: \.isEnabled, toEqual: true, timeout: 5), app.debugDescription)
        app.buttons["Start Test"].click()
        XCTAssertTrue(app.buttons["View Report"].waitForExistence(timeout: 15))
    }

    func testOpenVisionReportKeepsOriginalPhotosAcrossFolderChanges() throws {
        let app = XCUIApplication()
        let root = launch(app, host: "http://bakeoff-ui.invalid").deletingLastPathComponent()
        let other = root.appending(path: "Second collection")
        try preparePhotoCollection(in: root, comparison: true)
        try preparePhotoCollection(in: other, comparison: false)
        runPersonalPhotos(app)
        app.buttons["View Report"].click()
        XCTAssertTrue(app.staticTexts["LLM Bakeoff Report"].waitForExistence(timeout: 8))
        app.buttons["New Test"].click()
        chooseDataFolder(app, other)
        app.typeKey("`", modifierFlags: .command)
        app.radioButtons["Answers"].click()
        let question = app.descendants(matching: .any)["report-question-photo-001"].firstMatch
        XCTAssertTrue(question.waitForExistence(timeout: 5), app.debugDescription)
        question.click()
        XCTAssertTrue(app.staticTexts["Image 2"].waitForExistence(timeout: 5))
        question.click()
        XCTAssertTrue(app.staticTexts["Image 2"].waitForNonExistence(timeout: 3))
    }

    func testMyPhotosUsesSeparateVerifiedQuestionsAndReplays() throws {
        let app = XCUIApplication()
        let root = launch(app, host: "http://bakeoff-ui.invalid")
        try preparePhotoCollection(in: root.deletingLastPathComponent(), comparison: false)
        runPersonalPhotos(app)
        app.menuButtons["Run"].click()
        app.menuItems["Run This Question Set Again"].click()
        XCTAssertTrue(app.staticTexts["Saved question set"].waitForExistence(timeout: 8))
        app.buttons["Start Test"].click()
        XCTAssertTrue(app.buttons["View Report"].waitForExistence(timeout: 15))
        let files = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .map { $0.appending(path: "questions.json") }.filter { FileManager.default.fileExists(atPath: $0.path) }
        XCTAssertEqual(files.count, 2)
        let snapshots = try files.map { try Data(contentsOf: $0) }
        XCTAssertEqual(snapshots.first, snapshots.last)
        let snapshot = String(decoding: try XCTUnwrap(snapshots.first), as: UTF8.self)
        XCTAssertTrue(snapshot.contains("photo-001"))
        XCTAssertFalse(snapshot.contains("human_verified"))
    }

    func testRuntimeDefaultAndSmallContextWarning() throws {
        let app = XCUIApplication()
        let root = launch(app, host: "http://bakeoff-ui.invalid/tiny")
        app.typeKey(",", modifierFlags: .command)
        let picker = app.popUpButtons["response-limit"]
        XCTAssertTrue(picker.waitForExistence(timeout: 5), app.debugDescription)
        picker.click()
        app.menuItems["Runtime default"].firstMatch.click()
        let timeout = app.textFields["question-timeout"]
        XCTAssertTrue(timeout.waitForExistence(timeout: 5))
        XCTAssertEqual(timeout.value as? String, "600")
        timeout.click()
        app.typeKey("a", modifierFlags: .command)
        timeout.typeText("1200")
        timeout.typeKey(.return, modifierFlags: [])
        app.typeKey("w", modifierFlags: .command)
        XCTAssertTrue(app.staticTexts["Response limit: Runtime default"].waitForExistence(timeout: 5))
        app.buttons["Refresh Models"].click()
        let model = app.descendants(matching: .any)["runtime-model-fixture-model"].firstMatch
        XCTAssertTrue(model.waitForExistence(timeout: 10))
        model.click()
        let start = app.buttons["Start Test"]
        XCTAssertTrue(start.isEnabled, app.debugDescription)
        app.typeKey("r", modifierFlags: .command)
        let warning = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", "Only 256", "Only 256")).firstMatch
        XCTAssertTrue(warning.waitForExistence(timeout: 10), app.debugDescription)
        let directory = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: root,
            includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]).first)
        let data = try Data(contentsOf: directory.appendingPathComponent("manifest.json"))
        let manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(manifest["generation_max_tokens"] as? Int, 0)
        XCTAssertEqual(manifest["query_timeout_seconds"] as? Int, 1200)
        let models = try XCTUnwrap(manifest["models"] as? [[String: Any]])
        let params = try XCTUnwrap(models.first?["generation_params"] as? [String: Any])
        XCTAssertNil(params["max_tokens"])
        XCTAssertEqual(models.first?["loaded_context_tokens"] as? Int, 256)
    }

    func testAppDataFolderControlsNewRuns() throws {
        let app = XCUIApplication()
        let root = launch(app, host: "http://bakeoff-ui.invalid")
        let destination = root.deletingLastPathComponent().appending(path: "Benchmarks")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
        chooseDataFolder(app, destination)
        app.buttons["Refresh Models"].click()
        let model = app.descendants(matching: .any)["runtime-model-fixture-model"].firstMatch
        XCTAssertTrue(model.waitForExistence(timeout: 10))
        model.click()
        app.buttons["Start Test"].click()
        XCTAssertTrue(app.staticTexts["1 / 20 responses"].waitForExistence(timeout: 10))
        let runs = try FileManager.default.contentsOfDirectory(at: destination.appending(path: "Runs"),
            includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        XCTAssertEqual(runs.count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
    }

    func testRequestedContextRetriesAtThreeQuartersThenHalf() throws {
        let app = XCUIApplication()
        let root = launch(app, host: "http://bakeoff-ui.invalid/load")
        app.typeKey(",", modifierFlags: .command)
        let picker = app.popUpButtons["model-context"]
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        picker.click()
        app.menuItems["16,384 tokens"].firstMatch.click()
        app.typeKey("w", modifierFlags: .command)
        app.buttons["Refresh Models"].click()
        let model = app.descendants(matching: .any)["runtime-model-fixture-model"].firstMatch
        XCTAssertTrue(model.waitForExistence(timeout: 10))
        model.click()
        app.buttons["Start Test"].click()
        XCTAssertTrue(app.staticTexts["1 / 20 responses"].waitForExistence(timeout: 10))
        let folder = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil,
                                                                           options: [.skipsHiddenFiles]).first)
        let data = try Data(contentsOf: folder.appending(path: "manifest.json"))
        let manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let models = try XCTUnwrap(manifest["models"] as? [[String: Any]])
        XCTAssertEqual(manifest["requested_context_tokens"] as? Int, 16_384)
        XCTAssertEqual(models.first?["attempted_context_tokens"] as? [Int], [16_384, 12_288, 8_192])
        XCTAssertEqual(models.first?["loaded_context_tokens"] as? Int, 8_192)
    }

    func testClearInterruptedRunsRequiresConfirmation() throws {
        let app = XCUIApplication()
        let root = launch(app, host: "http://bakeoff-ui.invalid")
        app.buttons["Refresh Models"].click()
        let model = app.descendants(matching: .any)["runtime-model-fixture-model"].firstMatch
        XCTAssertTrue(model.waitForExistence(timeout: 10))
        model.click()
        app.buttons["Start Test"].click()
        XCTAssertTrue(app.staticTexts["1 / 20 responses"].waitForExistence(timeout: 10))
        app.buttons["Stop Test"].click()
        app.buttons["Stop and Save"].click()
        XCTAssertTrue(app.buttons["Resume Test"].waitForExistence(timeout: 8))
        app.buttons["New Test"].click()
        XCTAssertTrue(app.buttons["Clear"].waitForExistence(timeout: 5))
        app.buttons["Clear"].click()
        app.buttons["Cancel"].click()
        XCTAssertTrue(app.buttons["Open"].exists)
        app.buttons["Clear"].click()
        app.buttons["Move to Trash"].click()
        XCTAssertTrue(app.buttons["Clear"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil,
                                                                  options: [.skipsHiddenFiles]).isEmpty)
    }

    func testRunStopsResumesRetriesAndRepeatsExactQuestions() throws {
        let app = XCUIApplication()
        let root = launch(app, host: "http://bakeoff-ui.invalid")
        let refresh = app.buttons["Refresh Models"]
        XCTAssertTrue(refresh.waitForExistence(timeout: 10))
        refresh.click()
        let model = app.descendants(matching: .any)["runtime-model-fixture-model"].firstMatch
        XCTAssertTrue(model.waitForExistence(timeout: 10), app.debugDescription)
        model.click()
        let start = app.buttons["Start Test"]
        XCTAssertTrue(start.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        start.click()
        XCTAssertTrue(app.staticTexts["1 / 20 responses"].waitForExistence(timeout: 10))
        let directory = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]).first)
        let snapshotURL = directory.appendingPathComponent("questions.json")
        let original = try Data(contentsOf: snapshotURL)
        let responsesURL = directory.appendingPathComponent("responses")
        let files = try FileManager.default.contentsOfDirectory(at: responsesURL, includingPropertiesForKeys: nil)
        let first = try XCTUnwrap(files.first)
        let saved = try Data(contentsOf: first)
        let requestFile = root.deletingLastPathComponent().appendingPathComponent(".fixture-requests")
        let inFlight = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            (try? String(contentsOf: requestFile, encoding: .utf8)) == "2"
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [inFlight], timeout: 5), .completed)

        app.buttons["Stop Test"].click()
        let confirmation = app.buttons["Stop and Save"]
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5))
        confirmation.click()
        XCTAssertTrue(app.buttons["Resume Test"].waitForExistence(timeout: 8))
        app.terminate()
        app.launch()
        ensureMainWindow(app)
        XCTAssertTrue(app.buttons["Open"].waitForExistence(timeout: 10))
        checkSetupFits(app.windows.containing(.staticText, identifier: "New Test").firstMatch)
        app.buttons["Open"].click()
        XCTAssertTrue(app.buttons["Resume Test"].waitForExistence(timeout: 8))
        app.buttons["Resume Test"].click()
        XCTAssertTrue(app.buttons["Retry Failed Responses"].waitForExistence(timeout: 25))
        app.buttons["Retry Failed Responses"].click()
        XCTAssertTrue(app.staticTexts["20 responses · 0 errors"].waitForExistence(timeout: 15))
        XCTAssertEqual(try Data(contentsOf: first), saved)
        XCTAssertEqual(try Data(contentsOf: snapshotURL), original)

        app.menuButtons["Run"].click()
        app.menuItems["Run This Question Set Again"].click()
        XCTAssertTrue(app.staticTexts["Saved question set"].waitForExistence(timeout: 5))
        app.buttons["Refresh Models"].click()
        XCTAssertTrue(model.waitForExistence(timeout: 8))
        model.click()
        app.buttons["Start Test"].click()
        XCTAssertTrue(app.staticTexts["20 responses · 0 errors"].waitForExistence(timeout: 15))
        let secondRun = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]).first { $0 != directory })
        XCTAssertEqual(try Data(contentsOf: secondRun.appendingPathComponent("questions.json")), original)
    }

    @discardableResult
    private func launch(_ app: XCUIApplication, host: String? = nil) -> URL {
        let dataFolder = FileManager.default.temporaryDirectory.appendingPathComponent("bakeoff-ui-" + UUID().uuidString)
        let root = dataFolder.appending(path: "Runs", directoryHint: .isDirectory)
        do { try FileManager.default.createDirectory(at: dataFolder, withIntermediateDirectories: false) }
        catch { XCTFail(error.localizedDescription) }
        let suite = "local.llmbakeoff.ui." + UUID().uuidString
        app.launchEnvironment["BAKEOFF_UI_TEST_RUNS"] = root.path
        app.launchEnvironment["BAKEOFF_UI_TEST_PREFERENCES"] = suite
        if let host { app.launchEnvironment["BAKEOFF_UI_TEST_LM_STUDIO_HOST"] = host }
        addTeardownBlock {
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
            if FileManager.default.fileExists(atPath: dataFolder.path) { try FileManager.default.removeItem(at: dataFolder) }
        }
        app.launch()
        ensureMainWindow(app)
        return root
    }

    private func ensureMainWindow(_ app: XCUIApplication) {
        let window = app.windows.firstMatch
        if !window.waitForExistence(timeout: 2) {
            app.typeKey("n", modifierFlags: [.command])
        }
        XCTAssertTrue(window.waitForExistence(timeout: 5), app.debugDescription)
    }

    private func selectScoringFolder(_ app: XCUIApplication, action: String, destination: URL) {
        app.menuButtons["Scoring"].click()
        let item = app.menuItems[action]
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        item.click()
        app.typeKey("g", modifierFlags: [.command, .shift])
        app.typeText(destination.path)
        app.typeKey(.return, modifierFlags: [])
        let open = app.buttons["OKButton"]
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        open.click()
    }

    private func exportHandoff(_ app: XCUIApplication, in directory: URL) throws -> URL {
        let destination = directory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
        selectScoringFolder(app, action: "Export ChatGPT Work Handoff…", destination: destination)
        let exported = expectation(description: "Handoff folder is written")
        let deadline = Date().addingTimeInterval(10)
        var handoff: URL?
        while handoff == nil && Date() < deadline {
            handoff = try FileManager.default.contentsOfDirectory(at: destination, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
                .first { FileManager.default.fileExists(atPath: $0.appendingPathComponent("PROMPT.md").path) }
            if handoff == nil { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
        }
        if handoff != nil { exported.fulfill() }
        wait(for: [exported], timeout: 1)
        app.activate()
        return try XCTUnwrap(handoff)
    }

    func testRetryInvalidatesExportedHandoff() throws {
        let app = XCUIApplication()
        let root = launch(app, host: "http://bakeoff-ui.invalid").deletingLastPathComponent()
        // Start at the fixture's transient failure, skipping its hanging request.
        try "3".write(to: root.appending(path: ".fixture-requests"), atomically: true, encoding: .utf8)
        app.buttons["Refresh Models"].click()
        let model = app.descendants(matching: .any)["runtime-model-fixture-model"].firstMatch
        XCTAssertTrue(model.waitForExistence(timeout: 10))
        model.click()
        app.buttons["Start Test"].click()
        let retry = app.buttons["Retry Failed Responses"]
        XCTAssertTrue(retry.waitForExistence(timeout: 25))
        let previous = try exportHandoff(app, in: root)
        app.menuButtons["Run"].click()
        XCTAssertTrue(app.menuItems["Show Exported Handoff"].exists)
        app.typeKey(.escape, modifierFlags: [])
        retry.click()
        XCTAssertTrue(app.staticTexts["20 responses · 0 errors"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["Export Handoff…"].waitForExistence(timeout: 5))
        app.menuButtons["Run"].click()
        XCTAssertFalse(app.menuItems["Show Exported Handoff"].exists)
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(FileManager.default.fileExists(atPath: previous.appending(path: "PROMPT.md").path))
        let runs = try FileManager.default.contentsOfDirectory(at: root.appending(path: "Runs"),
            includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        let summaries = try XCTUnwrap(runs.first).appending(path: "by_question")
        let previousFiles = try FileManager.default.contentsOfDirectory(at: summaries, includingPropertiesForKeys: nil)
        let missing = try XCTUnwrap(previousFiles.first { $0.pathExtension == "md" })
        let original = try Data(contentsOf: missing)
        try FileManager.default.removeItem(at: missing)
        app.menuButtons["Run"].click()
        app.menuItems["Rebuild Markdown Summaries"].click()
        XCTAssertTrue(app.staticTexts["Markdown summaries rebuilt in by_question."].waitForExistence(timeout: 5))
        XCTAssertEqual(try Data(contentsOf: missing), original)
        let replacement = try exportHandoff(app, in: root)
        XCTAssertNotEqual(previous.lastPathComponent, replacement.lastPathComponent)
        XCTAssertTrue(app.buttons["Import Scores…"].waitForExistence(timeout: 5))
    }

    func testSavedRunOffersHandoffAndNativeReport() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("llm-ui-run-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("responses"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let questionSet: [String: Any] = ["version": 1, "categories": [["slug": "fixture"]], "questions": [["id": "q1", "slug": "fixture", "text": "A test question", "category_slug": "fixture", "is_agentic": true, "is_coding": true]]]
        let snapshot = try JSONSerialization.data(withJSONObject: questionSet, options: [.sortedKeys])
        try snapshot.write(to: directory.appendingPathComponent("questions.json"))
        let fingerprint = SHA256.hash(data: snapshot).map { String(format: "%02x", $0) }.joined()
        let manifest: [String: Any] = [
            "version": 1, "run_id": UUID().uuidString, "started_at": "2026-01-01T00:00:00Z",
            "questions_file": "questions.json", "question_count": 1, "models": [
                ["id": "fixture", "safe_id": "fixture", "queried": true],
                ["id": "second", "safe_id": "second", "queried": true]
            ],
            "by_question_dir": "by_question", "scores_dir": "scores", "reports_dir": "reports",
            "generation_max_tokens": 1024, "query_timeout_seconds": 60, "question_fingerprint": fingerprint,
            "question_selection": ["mode": "imported", "source_names": ["fixture"], "requested_count": 1, "category_allocation": ["fixture": 1]],
            "state": "inference_complete"
        ]
        try JSONSerialization.data(withJSONObject: manifest).write(to: directory.appendingPathComponent("manifest.json"))
        let app = XCUIApplication()
        launch(app)
        let openRun = app.buttons["Open Saved Run…"]
        XCTAssertTrue(openRun.waitForExistence(timeout: 15))
        openRun.click()
        app.typeKey("g", modifierFlags: [.command, .shift])
        app.typeText(directory.path)
        app.typeKey(.return, modifierFlags: [])
        let open = app.buttons["OKButton"]
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        open.click()
        XCTAssertTrue(app.menuButtons["Scoring"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Try PCC Directly"].exists)

        let scoring = app.menuButtons["Scoring"]
        scoring.click()
        app.menuItems["Export ChatGPT Work Handoff…"].click()
        XCTAssertTrue(app.buttons["OKButton"].waitForExistence(timeout: 5))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(app.buttons["OKButton"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(scoring.isEnabled)

        // A file in place of the issued directory forces a failure after staging.
        let blocked = directory.appending(path: "issued-handoffs")
        try Data().write(to: blocked)
        selectScoringFolder(app, action: "Export ChatGPT Work Handoff…", destination: directory)
        let ok = app.buttons["OK"].firstMatch
        XCTAssertTrue(ok.waitForExistence(timeout: 10))
        ok.click()
        XCTAssertTrue(ok.waitForNonExistence(timeout: 5))
        app.activate()
        XCTAssertTrue(scoring.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        try FileManager.default.removeItem(at: blocked)
        let folder = try exportHandoff(app, in: directory)
        // No results exist yet. A rejected import must release the run for retry.
        selectScoringFolder(app, action: "Import Scored Handoff and Generate Report…", destination: folder)
        XCTAssertTrue(ok.waitForExistence(timeout: 10))
        ok.click()
        XCTAssertTrue(ok.waitForNonExistence(timeout: 5))
        app.activate()
        XCTAssertTrue(scoring.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        XCTAssertFalse(app.staticTexts["LLM Bakeoff Report"].exists)
        let questionURL = folder.appendingPathComponent("questions/0001.json")
        let input = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: questionURL)) as? [String: Any])
        let contestants = try XCTUnwrap(input["contestants"] as? [[String: Any]])
        XCTAssertEqual(contestants.count, 2)
        var scores: [String: [String: String]] = [:]
        for entry in contestants {
            let label = try XCTUnwrap(entry["contestant"] as? String)
            scores[label] = ["error": try XCTUnwrap(entry["skip_reason"] as? String)]
        }
        var result = input.filter { ["run_id", "export_id", "question_id", "question_digest", "rubric"].contains($0.key) }
        result["scores"] = scores
        try JSONSerialization.data(withJSONObject: result).write(to: folder.appendingPathComponent("results/0001.json"))
        app.activate()
        selectScoringFolder(app, action: "Import Scored Handoff and Generate Report…", destination: folder)
        XCTAssertTrue(app.staticTexts["LLM Bakeoff Report"].waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(app.staticTexts["Rankings"].exists)
        XCTAssertFalse(app.sheets.firstMatch.exists)
        XCTAssertTrue(app.buttons["Done"].exists)
        let report = app.windows.containing(.staticText, identifier: "Rankings").firstMatch
        let categories = report.radioButtons["Categories"]
        XCTAssertTrue(categories.waitForExistence(timeout: 5), report.debugDescription)
        categories.click()
        let row = app.links["report-row-fixture"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        let results = app.windows.containing(.link, identifier: "report-row-fixture").firstMatch
        XCTAssertLessThan(results.staticTexts["fixture"].frame.minX, results.staticTexts["second"].frame.minX)
        XCTAssertEqual(results.staticTexts.matching(identifier: "0.0%").count, 2)
        row.click()
        XCTAssertTrue(app.staticTexts["Agentic coding"].waitForExistence(timeout: 5))
        let question = app.descendants(matching: .any)["report-question-q1"].firstMatch
        XCTAssertTrue(question.waitForExistence(timeout: 3), app.debugDescription)
        let search = app.textFields["report-search"]
        search.click()
        search.typeText("No such question")
        XCTAssertFalse(question.exists)
        app.typeKey("a", modifierFlags: .command)
        app.typeKey(.delete, modifierFlags: [])
        XCTAssertTrue(question.waitForExistence(timeout: 3))
        app.buttons["Export Summary PDF…"].click()
        let save = app.sheets["save-panel"].buttons["OKButton"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        app.typeKey("g", modifierFlags: [.command, .shift])
        app.typeText(directory.path)
        app.typeKey(.return, modifierFlags: [])
        save.click()
        let pdf = directory.appendingPathComponent("Bakeoff Summary.pdf")
        let written = expectation(for: NSPredicate { _, _ in FileManager.default.fileExists(atPath: pdf.path) }, evaluatedWith: nil)
        wait(for: [written], timeout: 8)
        XCTAssertTrue(try Data(contentsOf: pdf).starts(with: Data("%PDF".utf8)))
        XCTAssertGreaterThanOrEqual(question.frame.height, 32)
        question.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 4, dy: 5)).click()
        XCTAssertTrue(app.staticTexts["report-skip-fixture"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["report-skip-second"].exists)
        question.click()
        XCTAssertTrue(app.staticTexts["report-skip-second"].waitForNonExistence(timeout: 3))
        app.buttons["Done"].click()
        app.terminate()
        app.launch()
        ensureMainWindow(app)
        XCTAssertTrue(app.buttons["Open Saved Run…"].waitForExistence(timeout: 15))
        app.buttons["Open Saved Run…"].click()
        app.typeKey("g", modifierFlags: [.command, .shift])
        app.typeText(directory.path)
        app.typeKey(.return, modifierFlags: [])
        let reopen = app.buttons["OKButton"]
        XCTAssertTrue(reopen.waitForExistence(timeout: 10))
        reopen.click()
        let viewReport = app.buttons["View Report"]
        XCTAssertTrue(viewReport.waitForExistence(timeout: 10))
        viewReport.click()
        XCTAssertTrue(app.staticTexts["LLM Bakeoff Report"].waitForExistence(timeout: 10))
    }
}
