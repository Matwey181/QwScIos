import XCTest
final class EditorUITests:XCTestCase {
    func testUpdatedToolsKeepOriginalPanelLocations(){
        continueAfterFailure=false
        let app=XCUIApplication();app.launch()
        app.buttons["newProject"].tap();app.swipeUp();app.buttons["createProject"].tap()
        let insert=app.buttons["panel-add"]
        XCTAssertTrue(insert.waitForExistence(timeout:10));insert.tap()
        XCTAssertTrue(app.buttons["add-pen"].waitForExistence(timeout:5))
        XCTAssertTrue(app.buttons["add-polygon"].exists)
        let insertShot=XCTAttachment(screenshot:app.screenshot());insertShot.name="2.9.2 original insert layout";insertShot.lifetime = .keepAlways;add(insertShot)
        app.buttons["add-RECT"].tap();insert.tap()
        app.buttons["Меню"].tap();app.buttons["menu-animation"].tap()
        XCTAssertTrue(app.buttons["motion-done"].waitForExistence(timeout:5))
        let canvas=app.otherElements["editorCanvas"]
        XCTAssertTrue(canvas.exists,"Animation must keep the editor canvas visible")
        XCTAssertFalse(insert.exists,"Animation replaces the bottom dock")
        let shot=XCTAttachment(screenshot:app.screenshot());shot.name="2.9.2 inline animation panel";shot.lifetime = .keepAlways;add(shot)
        app.buttons["motion-done"].tap()
        XCTAssertTrue(insert.waitForExistence(timeout:5));insert.tap();app.buttons["add-pen"].tap()
        XCTAssertFalse(insert.exists,"Pen replaces the bottom dock")
        XCTAssertTrue(app.buttons["Отмена"].exists)
    }
    func testTextEditorOpensOnCreationAndDoubleTap() {
        continueAfterFailure=false
        let app=XCUIApplication();app.launch()
        app.buttons["newProject"].tap();app.swipeUp();app.buttons["createProject"].tap()
        let add=app.buttons["panel-add"]
        XCTAssertTrue(add.waitForExistence(timeout:10));add.tap()
        app.buttons["add-TEXT"].tap()
        let input=app.textViews["textEditorInput"]
        XCTAssertTrue(input.waitForExistence(timeout:10))
        input.tap();input.typeText(" edited")
        app.buttons["textEditorDone"].tap()
        XCTAssertTrue(input.waitForNonExistence(timeout:5))
        let canvas=app.otherElements["editorCanvas"]
        let point=canvas.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5)).withOffset(CGVector(dx:0,dy:-32))
        point.doubleTap()
        XCTAssertTrue(input.waitForExistence(timeout:5))
        XCTAssertTrue((input.value as? String)?.contains("edited") == true)
    }
    func testCreateEditReopenProject() {
        continueAfterFailure=false
        let app=XCUIApplication();app.launch()
        app.buttons["newProject"].tap()
        app.swipeUp()
        app.buttons["createProject"].tap()
        let addButton=app.buttons["panel-add"]
        XCTAssertTrue(addButton.waitForExistence(timeout:10));addButton.tap()
        let insertShot=XCTAttachment(screenshot:app.screenshot());insertShot.name="Original insert panel";insertShot.lifetime = .keepAlways;add(insertShot)
        let rect=app.buttons["add-RECT"]
        XCTAssertTrue(rect.waitForExistence(timeout:10));rect.tap()
        let undo=app.buttons["undo"]
        XCTAssertTrue(undo.waitForExistence(timeout:10));XCTAssertTrue(undo.isEnabled)
        let canvas=app.otherElements["editorCanvas"]
        canvas.pinch(withScale:1.5,velocity:1)
        canvas.pinch(withScale:0.75,velocity:-1)
        XCTAssertTrue(undo.isEnabled,"Pinching must not undo the inserted rectangle")
        XCTAssertFalse(app.buttons["Повторить"].isEnabled,"Pinching must not change redo history")
        undo.tap()
        let attachment=XCTAttachment(screenshot:app.screenshot());attachment.name="Qwel iOS editor";attachment.lifetime = .keepAlways;add(attachment)
        app.buttons["Закрыть редактор"].tap()
        XCTAssertTrue(app.buttons["newProject"].waitForExistence(timeout:10))
    }
}
