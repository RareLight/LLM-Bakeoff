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
        XCTAssertFalse(app.buttons["Export ChatGPT Work Handoff…"].exists)
        app.buttons["View Report"].click()
        XCTAssertTrue(app.staticTexts["LLM Bakeoff Report"].waitForExistence(timeout: 8))
        app.buttons["Done"].click()
        app.buttons["Run This Question Set Again"].click()
        XCTAssertTrue(app.staticTexts["Saved question set"].waitForExistence(timeout: 6))
        app.buttons["Start Test"].click()
        XCTAssertTrue(app.buttons["View Report"].waitForExistence(timeout: 20))
        let runs = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        XCTAssertEqual(runs.count, 2)
        let snapshots = try runs.map { try Data(contentsOf: $0.appending(path: "questions.json")) }
        XCTAssertEqual(snapshots.first, snapshots.last)
    }

    func testMyPhotosUsesSeparateVerifiedQuestionsAndReplays() throws {
        let app = XCUIApplication()
        let root = launch(app, host: "http://bakeoff-ui.invalid")
        let folder = root.appending(path: "My Photos")
        try FileManager.default.createDirectory(at: folder.appending(path: "images"), withIntermediateDirectories: true)
        let sample = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "vision/images/c3c0082f9ab37f4b.jpg")
        let image = try Data(contentsOf: sample)
        try image.write(to: folder.appending(path: "images/001.jpg"))
        let item: [String: Any] = [
            "id": "photo-001", "category_slug": "recognition", "image": "001.jpg",
            "sha256": SHA256.hash(data: image).map { String(format: "%02x", $0) }.joined(),
            "text": "Is this a dog? Reply yes or no.", "answer": "yes",
            "evidence": ["human_verified": true, "facts": ["A dog is visible."]] as [String: Any]
        ]
        let metadata: [String: Any] = ["format": "bakeoff-my-photos-v1", "items": [item]]
        try JSONSerialization.data(withJSONObject: metadata).write(to: folder.appending(path: "metadata.json"))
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
        app.buttons["Run This Question Set Again"].click()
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

    func testRunStopsResumesRetriesAndRepeatsExactQuestions() throws {
        let app = XCUIApplication()
        let root = launch(app, host: "http://bakeoff-ui.invalid")
        let refresh = app.buttons["Refresh Models"]
        XCTAssertTrue(refresh.waitForExistence(timeout: 10))
        refresh.click()
        let model = app.descendants(matching: .any)["runtime-model-fixture-model"].firstMatch
        XCTAssertTrue(model.waitForExistence(timeout: 10), app.debugDescription)
        model.click()
        app.buttons["Start Test"].click()
        XCTAssertTrue(app.staticTexts["1 / 20 responses"].waitForExistence(timeout: 10))
        let directory = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]).first)
        let snapshotURL = directory.appendingPathComponent("questions.json")
        let original = try Data(contentsOf: snapshotURL)
        let responsesURL = directory.appendingPathComponent("responses")
        let files = try FileManager.default.contentsOfDirectory(at: responsesURL, includingPropertiesForKeys: nil)
        let first = try XCTUnwrap(files.first)
        let saved = try Data(contentsOf: first)
        let requestFile = root.appendingPathComponent(".fixture-requests")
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
        app.buttons["Open"].click()
        XCTAssertTrue(app.buttons["Resume Test"].waitForExistence(timeout: 8))
        app.buttons["Resume Test"].click()
        XCTAssertTrue(app.buttons["Retry Failed Responses"].waitForExistence(timeout: 25))
        app.buttons["Retry Failed Responses"].click()
        XCTAssertTrue(app.staticTexts["20 responses · 0 errors"].waitForExistence(timeout: 15))
        XCTAssertEqual(try Data(contentsOf: first), saved)
        XCTAssertEqual(try Data(contentsOf: snapshotURL), original)

        app.buttons["Run This Question Set Again"].click()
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
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("bakeoff-ui-" + UUID().uuidString)
        let suite = "local.llmbakeoff.ui." + UUID().uuidString
        app.launchEnvironment["BAKEOFF_UI_TEST_RUNS"] = root.path
        app.launchEnvironment["BAKEOFF_UI_TEST_PREFERENCES"] = suite
        if let host { app.launchEnvironment["BAKEOFF_UI_TEST_LM_STUDIO_HOST"] = host }
        addTeardownBlock {
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
            if FileManager.default.fileExists(atPath: root.path) { try FileManager.default.removeItem(at: root) }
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

    func testSavedRunOffersHandoffAndNativeReport() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("llm-ui-run-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("responses"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let questionSet: [String: Any] = ["version": 1, "categories": [["slug": "fixture"]], "questions": [["id": "q1", "slug": "fixture", "text": "A test question", "category_slug": "fixture"]]]
        let snapshot = try JSONSerialization.data(withJSONObject: questionSet, options: [.sortedKeys])
        try snapshot.write(to: directory.appendingPathComponent("questions.json"))
        let fingerprint = SHA256.hash(data: snapshot).map { String(format: "%02x", $0) }.joined()
        let manifest: [String: Any] = [
            "version": 1, "run_id": UUID().uuidString, "started_at": "2026-01-01T00:00:00Z",
            "questions_file": "questions.json", "question_count": 1, "models": [["id": "fixture", "safe_id": "fixture", "queried": true]],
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
        XCTAssertTrue(app.buttons["Export ChatGPT Work Handoff…"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Import Scored Handoff and Generate Report…"].exists)
        XCTAssertFalse(app.buttons["Try PCC Directly"].exists)

        let destination = directory.appendingPathComponent("handoff-destination")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
        app.buttons["Export ChatGPT Work Handoff…"].click()
        app.typeKey("g", modifierFlags: [.command, .shift])
        app.typeText(destination.path)
        app.typeKey(.return, modifierFlags: [])
        let exportOpen = app.buttons["OKButton"]
        XCTAssertTrue(exportOpen.waitForExistence(timeout: 10))
        exportOpen.click()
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
        let folder = try XCTUnwrap(handoff)
        let questionURL = folder.appendingPathComponent("questions/0001.json")
        let input = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: questionURL)) as? [String: Any])
        let contestants = try XCTUnwrap(input["contestants"] as? [[String: Any]])
        let first = try XCTUnwrap(contestants.first)
        let label = try XCTUnwrap(first["contestant"] as? String)
        let reason = try XCTUnwrap(first["skip_reason"] as? String)
        var result = input.filter { ["run_id", "export_id", "question_id", "question_digest", "rubric"].contains($0.key) }
        result["scores"] = [label: ["error": reason]]
        try JSONSerialization.data(withJSONObject: result).write(to: folder.appendingPathComponent("results/0001.json"))
        app.activate()
        app.buttons["Import Scored Handoff and Generate Report…"].click()
        app.typeKey("g", modifierFlags: [.command, .shift])
        app.typeText(folder.path)
        app.typeKey(.return, modifierFlags: [])
        let importOpen = app.buttons["OKButton"]
        XCTAssertTrue(importOpen.waitForExistence(timeout: 10))
        importOpen.click()
        XCTAssertTrue(app.staticTexts["LLM Bakeoff Report"].waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(app.staticTexts["Rankings"].exists)
        XCTAssertTrue(app.buttons["Done"].exists)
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
