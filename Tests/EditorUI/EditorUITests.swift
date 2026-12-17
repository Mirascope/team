import XCTest

final class EditorUITests: XCTestCase {
  @MainActor func testSignedOutHome() {
    let app = XCUIApplication()
    app.launchArguments = ["--layout-fixture", "--signed-out"]
    app.launch()
    let login = app.buttons["Sign in with Google"]
    XCTAssertTrue(login.waitForExistence(timeout: 5))
    XCTAssertEqual(login.frame.midX, app.frame.midX, accuracy: 1)
    XCTAssertEqual(login.frame.midY, app.frame.midY, accuracy: 1)
    for label in ["Chat", "Home", "Mira", "Account menu"] {
      XCTAssertFalse(app.buttons[label].exists)
    }
    XCTAssertTrue(app.tabBars.count == 0)
    XCTAssertFalse(app.staticTexts["homeGreeting"].exists)
    XCTAssertTrue(app.images["Mirascope"].firstMatch.exists)
    shot("signedOut")
  }
  @MainActor func testAppearanceAndGreeting() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchArguments = ["--layout-fixture"]
    app.launch()
    let greeting = app.staticTexts["homeGreeting"]
    XCTAssertTrue(greeting.waitForExistence(timeout: 5))
    XCTAssertTrue(greeting.label.hasSuffix(", Will"))
    XCTAssertEqual(greeting.frame.minX, app.frame.minX + 20, accuracy: 2)
    func profile() {
      app.buttons["Account menu"].firstMatch.tap()
      app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Profile")).firstMatch.tap()
      XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 4))
    }
    profile()
    app.buttons["Dark"].tap()
    app.buttons["Done"].tap()
    XCTAssertTrue(greeting.waitForExistence(timeout: 4))
    app.terminate()
    app.launch()
    XCTAssertTrue(greeting.waitForExistence(timeout: 5))
    shot("nightHome")
    app.buttons["Chat"].firstMatch.tap()
    app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "June")).firstMatch.tap()
    XCTAssertTrue(app.staticTexts["conversationTitle"].waitForExistence(timeout: 4))
    shot("nightChat")
    app.buttons["Mira"].firstMatch.tap()
    XCTAssertTrue(app.textViews["Message Mira"].waitForExistence(timeout: 4))
    shot("nightAgent")
    profile()
    XCTAssertTrue(app.buttons["Dark"].isSelected)
    app.buttons["Light"].tap()
    XCTAssertTrue(app.buttons["Light"].isSelected)
    app.buttons["System"].tap()
    XCTAssertTrue(app.buttons["System"].isSelected)
  }
  @MainActor func testCoverActionsAndTitles() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchArguments = ["--layout-fixture"]
    app.launch()
    let account = app.buttons["Account menu"].firstMatch
    let home = app.images["Mirascope"].firstMatch
    XCTAssertTrue(home.waitForExistence(timeout: 5))
    XCTAssertEqual(home.frame.minX, app.frame.minX + 20, accuracy: 1)
    shot("coverHome")
    XCTAssertTrue(account.isHittable)
    XCTAssertGreaterThan(account.frame.midX, app.frame.maxX - 84)
    let railX = account.frame.midX
    for tab in ["Mira", "Chat"] {
      app.buttons[tab].firstMatch.tap()
      let title = app.staticTexts[tab].firstMatch
      XCTAssertTrue(title.waitForExistence(timeout: 4))
      XCTAssertLessThan(title.frame.minX, app.frame.minX + 30)
      XCTAssertLessThan(title.frame.midY, app.frame.minY + 68)
      XCTAssertEqual(account.frame.midX, railX, accuracy: 1)
    }
    let room = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "June")).firstMatch
    room.tap()
    XCTAssertTrue(app.staticTexts["conversationTitle"].waitForExistence(timeout: 3))
    XCTAssertEqual(account.frame.midX, railX, accuracy: 1)
    account.tap()
    let profile = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Profile"))
      .firstMatch
    XCTAssertTrue(profile.waitForExistence(timeout: 3))
    profile.tap()
    XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 3))
    app.buttons["Done"].tap()
    XCTAssertTrue(app.textViews["Message"].waitForExistence(timeout: 3))
  }
  @MainActor func testDevelopmentSignOutWarning() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchArguments = ["--layout-fixture"]
    app.launch()
    app.buttons["Account menu"].tap()
    app.buttons["Sign out"].tap()
    let warning = app.alerts["Sign out of this development account?"]
    XCTAssertTrue(warning.waitForExistence(timeout: 3))
    warning.buttons["Cancel"].tap()
    XCTAssertTrue(app.buttons["Sign out"].isHittable)
  }
  @MainActor func testSidebar() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchArguments = ["--layout-fixture", "--portrait-preview"]
    app.launch()
    app.buttons["Chat"].firstMatch.tap()
    let hide = app.buttons["Hide conversations"].firstMatch
    let show = app.buttons["Show conversations"].firstMatch
    XCTAssertTrue(hide.waitForExistence(timeout: 4))
    let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "June")).firstMatch
    row.tap()
    XCTAssertTrue(show.waitForExistence(timeout: 4))
    shot("portrait")
    show.tap()
    XCTAssertTrue(hide.waitForExistence(timeout: 4))
    shot("sidebar")
    hide.tap()
    XCTAssertTrue(show.waitForExistence(timeout: 4))
    XCTAssertTrue(app.textViews["Message"].exists)
  }
  @MainActor func testConversationList() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchArguments = ["--layout-fixture"]
    app.launch()
    app.buttons["Chat"].firstMatch.tap()
    let search = app.textFields["Search"]
    XCTAssertTrue(search.waitForExistence(timeout: 5))
    search.tap()
    search.typeText("June")
    let thread = app.buttons.containing(.staticText, identifier: "June").firstMatch
    let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "June")).firstMatch
    XCTAssertTrue(row.waitForExistence(timeout: 3) || thread.exists)
    (row.exists ? row : thread).tap()
    let editor = app.textViews["Message"]
    XCTAssertTrue(editor.waitForExistence(timeout: 4))
    let title = app.staticTexts["conversationTitle"].firstMatch
    XCTAssertTrue(title.waitForExistence(timeout: 4))
    let position = title.frame.midY
    let history = app.scrollViews.firstMatch
    history.swipeDown(velocity: .slow)
    shot("scroll")
    XCTAssertTrue(app.frame.contains(title.frame))
    XCTAssertEqual(title.frame.midY, position, accuracy: 1)
    editor.tap()
    editor.typeText("Unsent draft")
    let expand = app.buttons["Expand composer"]
    XCTAssertTrue(expand.waitForExistence(timeout: 3))
    // Exercise the visible name capsule, below the avatar in the combined label.
    title.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.82)).tap()
    XCTAssertTrue(expand.waitForNonExistence(timeout: 3))
    XCTAssertEqual(editor.value as? String, "Unsent draft")
  }
  @MainActor func testEditor() throws {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchArguments = ["--editor-fixture"]
    app.launch()
    let agent = app.buttons["Mira"].firstMatch
    XCTAssertTrue(agent.waitForExistence(timeout: 8), app.debugDescription)
    agent.tap()
    let editor = app.textViews.firstMatch
    XCTAssertTrue(editor.waitForExistence(timeout: 3))
    editor.tap()
    let expand = app.buttons["Expand composer"]
    XCTAssertTrue(expand.waitForExistence(timeout: 3))
    app.buttons["Bold"].tap()
    editor.typeText("Draft")
    shot("focus")
    expand.tap()
    let collapse = app.buttons["Collapse composer"]
    XCTAssertTrue(collapse.waitForExistence(timeout: 3))
    XCTAssertEqual(app.textViews.firstMatch.value as? String, "Draft")
    shot("full")
    collapse.tap()
    XCTAssertTrue(collapse.waitForNonExistence(timeout: 4))
    editor.tap()
    XCTAssertTrue(expand.waitForExistence(timeout: 3))
    app.staticTexts["Mira"].firstMatch.tap()
    XCTAssertTrue(expand.waitForNonExistence(timeout: 4))
    XCTAssertEqual(editor.value as? String, "Draft")
    shot("blur")
    app.buttons["Attach local files"].tap()
    XCTAssertTrue(app.buttons["Cancel"].firstMatch.waitForExistence(timeout: 5))
    app.buttons["Cancel"].firstMatch.tap()
    XCTAssertEqual(editor.value as? String, "Draft")
  }
  @MainActor func testPrivateAttachment() throws {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchArguments = ["--editor-fixture", "--test-local-file"]
    app.launch()
    let remove = app.buttons["Remove Meadow.txt"]
    XCTAssertTrue(remove.waitForExistence(timeout: 8))
    let editor = app.textViews.firstMatch
    editor.tap()
    editor.typeText("Review this")
    shot("files")
    app.buttons["Send"].firstMatch.tap()
    XCTAssertTrue(app.buttons["Send files to ChatGPT"].waitForExistence(timeout: 4))
    // Regular-width presentations use a tap-away popover instead of a cancel row.
    let outside = app.otherElements["PopoverDismissRegion"].firstMatch
    if outside.exists {
      outside.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.4)).tap()
    } else {
      app.buttons["Cancel"].firstMatch.tap()
    }
    XCTAssertTrue(app.buttons["Send files to ChatGPT"].waitForNonExistence(timeout: 3))
    remove.tap()
    XCTAssertTrue(remove.waitForNonExistence(timeout: 4))
    XCTAssertEqual(editor.value as? String, "Review this")
  }
  @MainActor func testGitHubSetup() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchArguments = ["--layout-fixture", "--github-fixture"]
    app.launch()
    app.buttons["Mira"].firstMatch.tap()
    app.buttons["Mira options"].firstMatch.tap()
    app.buttons["GitHub"].firstMatch.tap()
    let create = app.buttons["Create Mira’s GitHub App"].firstMatch
    XCTAssertTrue(create.waitForExistence(timeout: 5))
    XCTAssertTrue(app.staticTexts["Mirascope/team"].firstMatch.exists)
    shot("githubSetup")
    create.tap()
    let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    let allow = system.buttons["Continue"].firstMatch
    if allow.waitForExistence(timeout: 3) { allow.tap() }
    let local = app.buttons["Continue"].firstMatch
    if local.exists { local.tap() }
    let form = app.webViews.buttons["Continue to GitHub"].firstMatch
    let opened = form.waitForExistence(timeout: 6)
    shot("githubManifest")
    XCTAssertTrue(opened)
  }

  @MainActor func testAgentWork() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchArguments = ["--layout-fixture", "--pi-fixture"]
    app.launch()
    app.buttons["Mira"].firstMatch.tap()
    func send(_ value: String) {
      let editor = app.textViews.firstMatch
      XCTAssertTrue(editor.waitForExistence(timeout: 5))
      editor.tap()
      editor.typeText(value)
      app.buttons["Send"].firstMatch.tap()
    }
    send("Build")
    let progress = app.buttons["View progress"].firstMatch
    XCTAssertTrue(progress.waitForExistence(timeout: 9))
    shot("agentRunning")
    progress.tap()
    XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 3))
    shot("agentReport")
    app.buttons["Done"].tap()
    send("Focus on the composer")
    let jump = app.buttons["Jump to steering message"].firstMatch
    XCTAssertTrue(jump.waitForExistence(timeout: 4))
    let reply = app.staticTexts["I’ll focus on the composer."].firstMatch
    XCTAssertTrue(reply.waitForExistence(timeout: 9))
    XCTAssertFalse(
      app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Replies to")).firstMatch
        .exists)
    XCTAssertTrue(app.buttons["Show replies"].firstMatch.exists)
    shot("agentSteered")
    jump.tap()
    reply.tap()
    XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 4))
    shot("agentThread")
    app.buttons["Done"].tap()
    reply.press(forDuration: 0.75)
    XCTAssertTrue(app.buttons["React 🎉"].waitForExistence(timeout: 4))
    shot("agentActions")
    app.buttons["React 🎉"].tap()
    XCTAssertTrue(app.staticTexts["🎉"].firstMatch.waitForExistence(timeout: 3))
    send("Build")
    XCTAssertTrue(progress.waitForExistence(timeout: 9))
    app.buttons["Stop"].firstMatch.tap()
    XCTAssertTrue(progress.waitForNonExistence(timeout: 4))
  }
  @MainActor func testAgentApproval() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchArguments = ["--layout-fixture", "--pi-fixture"]
    app.launch()
    app.buttons["Mira"].firstMatch.tap()
    let editor = app.textViews.firstMatch
    XCTAssertTrue(editor.waitForExistence(timeout: 5))
    editor.tap()
    editor.typeText("Propose")
    app.buttons["Send"].firstMatch.tap()
    let review = app.buttons["Review"].firstMatch
    XCTAssertTrue(review.waitForExistence(timeout: 10))
    review.tap()
    let approve = app.buttons["Save and commit"]
    XCTAssertTrue(approve.waitForExistence(timeout: 4))
    shot("agentEdit")
    approve.tap()
    XCTAssertTrue(
      app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Local commit "))
        .firstMatch.waitForExistence(timeout: 5))
    app.buttons["Done"].tap()
    editor.tap()
    editor.typeText("/workspace")
    app.buttons["Send"].firstMatch.tap()
    let card = app.buttons["View work, Duo workspace"].firstMatch
    XCTAssertTrue(card.waitForExistence(timeout: 8))
    card.tap()
    XCTAssertTrue(
      app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Note.md")).firstMatch
        .waitForExistence(timeout: 5))
    shot("agentLocal")
  }
  @MainActor func testAgentEditAndUndo() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchArguments = ["--layout-fixture", "--pi-fixture"]
    app.launch()
    app.buttons["Mira"].firstMatch.tap()
    let editor = app.textViews.firstMatch
    XCTAssertTrue(editor.waitForExistence(timeout: 5))
    editor.tap()
    editor.typeText("Review")
    app.buttons["Send"].firstMatch.tap()
    let post = app.staticTexts["Review"].firstMatch
    XCTAssertTrue(post.waitForExistence(timeout: 2))
    post.press(forDuration: 0.62)
    let edit = app.buttons["Edit"].firstMatch
    XCTAssertTrue(edit.waitForExistence(timeout: 3))
    edit.tap()
    let entry = app.textViews.firstMatch
    entry.tap()
    entry.typeText(" now")
    app.buttons["Save"].firstMatch.tap()
    XCTAssertTrue(app.staticTexts["Edited"].firstMatch.waitForExistence(timeout: 3))
    app.buttons["Undo Send"].firstMatch.tap()
    XCTAssertTrue(app.staticTexts["What’s on your mind?"].firstMatch.waitForExistence(timeout: 3))
  }
  @MainActor func testConfirmProfile() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchArguments = ["--layout-fixture", "--profile-fixture"]
    app.launch()
    XCTAssertTrue(app.staticTexts["Confirm your profile"].waitForExistence(timeout: 5))
    XCTAssertFalse(app.buttons["Mira"].exists)
    let name = app.textFields["Your name"]
    XCTAssertEqual(name.value as? String, "Will")
    shot("profileSetup")
    name.tap()
    name.typeText("iam")
    app.buttons["Continue"].tap()
    let greeting = app.staticTexts["homeGreeting"]
    XCTAssertTrue(greeting.waitForExistence(timeout: 5))
    XCTAssertTrue(greeting.label.hasSuffix(", William"), greeting.label)
  }
  @MainActor func testComposerHeight() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchArguments = ["--editor-fixture"]
    app.launch()
    app.buttons["Mira"].firstMatch.tap()
    let editor = app.textViews.firstMatch
    XCTAssertTrue(editor.waitForExistence(timeout: 5))
    editor.tap()
    XCTAssertTrue(app.buttons["Expand composer"].waitForExistence(timeout: 3))
    XCTAssertLessThanOrEqual(editor.frame.height, 65)
    let height = editor.frame.height
    shot("shortDraft")
    editor.typeText("One\nTwo\nThree\nFour")
    shot("growingDraft")
    XCTAssertGreaterThan(editor.frame.height, height + 30)
  }
  @MainActor func shot(_ name: String) {
    let file = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    file.name = name
    file.lifetime = .keepAlways
    add(file)
  }
}
